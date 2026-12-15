import Foundation

final class PluginTestRPCClient: @unchecked Sendable {
    private let executableURL: URL
    private let workingDir: URL
    private let extraEnvironment: [String: String]
    private let process = Process()
    private var stdinHandle: FileHandle?
    private let lock = NSLock()
    private var nextID = 1
    private var stdoutBuffer = Data()
    private var responses: [String: JsonRpcEnvelope] = [:]
    private var waiters: [String: CheckedContinuation<JsonRpcEnvelope, Error>] = [:]
    private var exitWaiters: [UUID: CheckedContinuation<Int32?, Never>] = [:]
    private var terminated = false
    private var exitCode: Int32?

    init(executableURL: URL, workingDir: URL, extraEnvironment: [String: String] = [:]) {
        self.executableURL = executableURL
        self.workingDir = workingDir
        self.extraEnvironment = extraEnvironment
    }

    func launch() throws {
        process.executableURL = executableURL
        process.currentDirectoryURL = workingDir
        var env = ProcessInfo.processInfo.environment
        for (k, v) in extraEnvironment { env[k] = v }
        process.environment = env

        let inPipe = Pipe()
        let outPipe = Pipe()
        process.standardInput = inPipe
        process.standardOutput = outPipe
        process.standardError = FileHandle.nullDevice

        outPipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            self?.receiveStdout(h.availableData)
        }
        process.terminationHandler = { [weak self] p in
            outPipe.fileHandleForReading.readabilityHandler = nil
            self?.handleExit(p.terminationStatus)
        }
        try process.run()
        stdinHandle = inPipe.fileHandleForWriting
    }

    func sendRequest(method: String, params: JSONValue) -> JsonRpcID {
        lock.lock()
        let num = nextID
        nextID += 1
        lock.unlock()
        let id = JsonRpcID.int(num)
        let env = JsonRpcEnvelope(id: id, method: method, params: params)
        if let line = try? JsonRpcCodec.encodeLine(env) {
            try? write(line)
        }
        return id
    }

    func sendCancel(id: JsonRpcID) {
        let env = JsonRpcEnvelope(method: "$/cancelRequest", params: .object(["id": id.jsonValue]))
        if let line = try? JsonRpcCodec.encodeLine(env) {
            try? write(line)
        }
    }

    func awaitResponse(id: JsonRpcID, timeoutSeconds: Double) async throws -> JsonRpcEnvelope {
        let key = id.stringKey
        return try await withThrowingTaskGroup(of: JsonRpcEnvelope.self) { group in
            group.addTask {
                try await withTaskCancellationHandler {
                    try await withCheckedThrowingContinuation { cont in
                        self.lock.lock()
                        if Task.isCancelled {
                            self.lock.unlock()
                            cont.resume(throwing: CancellationError())
                        } else if let existing = self.responses.removeValue(forKey: key) {
                            self.lock.unlock()
                            cont.resume(returning: existing)
                        } else if self.terminated {
                            self.lock.unlock()
                            cont.resume(throwing: PluginError(code: .pluginCrashed, message: "Plug-in exited before responding"))
                        } else {
                            self.waiters[key] = cont
                            self.lock.unlock()
                        }
                    }
                } onCancel: {
                    self.cancelResponseWait(key: key)
                }
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
                throw PluginError(code: .startTimeout, message: "Timed out after \(Int(timeoutSeconds)) s")
            }
            guard let first = try await group.next() else {
                throw PluginError(code: .startTimeout, message: "Timed out")
            }
            group.cancelAll()
            return first
        }
    }

    func call(method: String, params: JSONValue, timeoutSeconds: Double) async throws -> JSONValue {
        let id = sendRequest(method: method, params: params)
        let env = try await awaitResponse(id: id, timeoutSeconds: timeoutSeconds)
        if let err = env.error {
            let code = err.data.flatMap { PluginErrorCode(rawValue: $0.code) } ?? .internal
            throw PluginError(code: code, message: err.message, retryAfterSeconds: err.data?.retryAfterSeconds)
        }
        return env.result ?? .object([:])
    }

    func closeStdin() {
        try? stdinHandle?.close()
        stdinHandle = nil
    }

    func waitForExit(timeoutSeconds: Double) async -> Int32? {
        let id = UUID()
        return await withTaskGroup(of: Int32?.self) { group in
            group.addTask {
                await withTaskCancellationHandler {
                    await withCheckedContinuation { cont in
                        self.lock.lock()
                        if Task.isCancelled || self.terminated {
                            let code = self.exitCode
                            self.lock.unlock()
                            cont.resume(returning: code)
                        } else {
                            self.exitWaiters[id] = cont
                            self.lock.unlock()
                        }
                    }
                } onCancel: {
                    self.cancelExitWait(id: id)
                }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    func terminate() {
        closeStdin()
        if process.isRunning { process.terminate() }
    }

    // A task group waits for all its children, including the losing continuation.
    private func cancelResponseWait(key: String) {
        lock.lock()
        let waiter = waiters.removeValue(forKey: key)
        lock.unlock()
        waiter?.resume(throwing: CancellationError())
    }

    private func cancelExitWait(id: UUID) {
        lock.lock()
        let waiter = exitWaiters.removeValue(forKey: id)
        lock.unlock()
        waiter?.resume(returning: nil)
    }

    private func write(_ data: Data) throws {
        guard let stdinHandle else { return }
        if #available(macOS 10.15.4, *) {
            try stdinHandle.write(contentsOf: data)
        } else {
            stdinHandle.write(data)
        }
    }

    private func receiveStdout(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.lock()
        stdoutBuffer.append(data)
        var lines: [Data] = []
        while let nl = stdoutBuffer.firstIndex(of: 0x0A) {
            var line = Data(stdoutBuffer[stdoutBuffer.startIndex..<nl])
            stdoutBuffer.removeSubrange(stdoutBuffer.startIndex...nl)
            if line.last == 0x0D { line.removeLast() }
            if !line.isEmpty { lines.append(line) }
        }
        lock.unlock()

        for line in lines {
            guard let env = try? JsonRpcCodec.decoder.decode(JsonRpcEnvelope.self, from: line),
                  let id = env.id else { continue }
            let key = id.stringKey
            lock.lock()
            if let waiter = waiters.removeValue(forKey: key) {
                lock.unlock()
                waiter.resume(returning: env)
            } else {
                responses[key] = env
                lock.unlock()
            }
        }
    }

    private func handleExit(_ status: Int32) {
        lock.lock()
        terminated = true
        exitCode = status
        let pending = waiters
        waiters.removeAll()
        let exits = exitWaiters
        exitWaiters.removeAll()
        lock.unlock()

        for (_, cont) in pending {
            cont.resume(throwing: PluginError(code: .pluginCrashed, message: "Plug-in exited (status \(status))"))
        }
        for cont in exits.values {
            cont.resume(returning: status)
        }
    }
}
