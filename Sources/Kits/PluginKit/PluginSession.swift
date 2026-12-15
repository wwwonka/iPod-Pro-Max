import Foundation

actor PluginSession {
    struct PendingRequest {
        var continuation: CheckedContinuation<JSONValue, Error>
        var onProgress: (@Sendable (PluginProgress) async -> Void)?
        var onPartialCandidates: (@Sendable ([Candidate]) async -> Void)?
    }

    let id: String
    let manifest: PluginManifest
    var name: String { manifest.name }
    let rootURL: URL
    let executableURL: URL?
    let hostInfo: PluginHostInfo
    let paths: PluginPaths
    let settingsProvider: @Sendable () async -> [String: JSONValue]
    let onStateChanged: (@Sendable (ExternalPluginProcessState, PluginStatusUpdate?) -> Void)?
    let onLogLine: (@Sendable (PluginLogEntry) -> Void)?
    let onAccountStatus: (@Sendable (PluginAccountStatus) -> Void)?

    private(set) var processState: ExternalPluginProcessState = .stopped
    private var lastStatusUpdate: PluginStatusUpdate?
    private var transport: PluginProcessTransport?
    private var process: Process? { transport?.process }
    private var stdoutBuffer = Data()
    private var stdoutScanOffset = 0
    private var stderrBuffer = Data()
    private var stderrScanOffset = 0
    private var pending: [String: PendingRequest] = [:]
    private var nextRequestID = 1
    private var activeLeases = 0
    private var hasShareLease = false
    private var startupTask: Task<PluginInitializeResult, Error>?
    private var initializeResult: PluginInitializeResult?
    private var intentionalShutdown = false
    /// The stop under way: who needs the plug-in meanwhile waits, then starts it again.
    private var stopping: Task<Void, Never>?
    private var crashTimestamps: [Date] = []
    private var rpcLoggingEnabled = false
    private var lastProgressPublish: [String: UInt64] = [:]

    init(
        id: String,
        manifest: PluginManifest,
        rootURL: URL,
        executableURL: URL?,
        hostInfo: PluginHostInfo,
        paths: PluginPaths,
        settingsProvider: @escaping @Sendable () async -> [String: JSONValue],
        onStateChanged: (@Sendable (ExternalPluginProcessState, PluginStatusUpdate?) -> Void)?,
        onLogLine: (@Sendable (PluginLogEntry) -> Void)?,
        onAccountStatus: (@Sendable (PluginAccountStatus) -> Void)?
    ) {
        self.id = id
        self.manifest = manifest
        self.rootURL = rootURL
        self.executableURL = executableURL
        self.hostInfo = hostInfo
        self.paths = paths
        self.settingsProvider = settingsProvider
        self.onStateChanged = onStateChanged
        self.onLogLine = onLogLine
        self.onAccountStatus = onAccountStatus
    }

    var isProcessRunning: Bool {
        process?.isRunning == true && initializeResult != nil
    }

    func setRPCLoggingEnabled(_ enabled: Bool) {
        rpcLoggingEnabled = enabled
    }

    func setShareLease(_ active: Bool) {
        hasShareLease = active
    }

    func restart() async {
        crashTimestamps.removeAll()
        await shutdown(timeoutSeconds: 2.0)
        updateState(.stopped, status: nil)
    }

    func getInitializeResult() async throws -> PluginInitializeResult {
        try await ensureStarted()
    }

    func withLease<T: Sendable>(_ operation: () async throws -> T) async throws -> T {
        activeLeases += 1
        do {
            _ = try await ensureStarted()
            let value = try await operation()
            activeLeases = max(0, activeLeases - 1)
            await shutdownIfIdle()
            return value
        } catch {
            activeLeases = max(0, activeLeases - 1)
            await shutdownIfIdle()
            throw error
        }
    }

    func shutdownIfIdle() async {
        guard activeLeases == 0, !hasShareLease, process != nil else { return }
        await shutdown(timeoutSeconds: 5.0)
    }

    private func ensureStarted() async throws -> PluginInitializeResult {
        while let stopping { await stopping.value }
        if case .error(let msg) = processState {
            throw PluginError(code: .launchFailed, message: msg)
        }
        if let initializeResult, process?.isRunning == true {
            return initializeResult
        }
        if let startupTask {
            return try await startupTask.value
        }

        let task = Task { () throws -> PluginInitializeResult in
            try await self.launchAndInitialize()
        }
        startupTask = task
        do {
            let result = try await task.value
            startupTask = nil
            return result
        } catch {
            startupTask = nil
            throw error
        }
    }

    private func launchAndInitialize() async throws -> PluginInitializeResult {
        guard let executableURL else {
            let msg = "Not available on \(PluginPlatform.osDisplayName)"
            updateState(.error(msg), status: nil)
            throw PluginError(code: .launchFailed, message: msg)
        }
        let fm = FileManager.default
        guard fm.fileExists(atPath: executableURL.path) else {
            let msg = "Plug-in executable not found: \(executableURL.lastPathComponent)"
            updateState(.error(msg), status: nil)
            throw PluginError(code: .launchFailed, message: msg)
        }
        guard fm.isExecutableFile(atPath: executableURL.path) else {
            let msg = "Plug-in executable is not executable: \(executableURL.lastPathComponent)"
            updateState(.error(msg), status: nil)
            throw PluginError(code: .launchFailed, message: msg)
        }

        try? fm.createDirectory(atPath: paths.data, withIntermediateDirectories: true)
        try? fm.createDirectory(atPath: paths.cache, withIntermediateDirectories: true)
        try? fm.createDirectory(atPath: paths.temp, withIntermediateDirectories: true)

        updateState(.starting, status: nil)
        intentionalShutdown = false
        stdoutBuffer.removeAll(keepingCapacity: false)
        stdoutScanOffset = 0
        stderrBuffer.removeAll(keepingCapacity: false)
        stderrScanOffset = 0

        let transport: PluginProcessTransport
        do {
            transport = try PluginProcessTransport(
                executableURL: executableURL,
                rootURL: rootURL,
                onTermination: { [weak self] process, status in
                    Task { await self?.handleTermination(of: process, status: status) }
                }
            )
        } catch {
            let msg = "Couldn't start \(name): \(error.localizedDescription)"
            updateState(.error(msg), status: nil)
            throw PluginError(code: .launchFailed, message: msg)
        }
        self.transport = transport
        Task { [weak self, stdout = transport.stdout] in
            for await chunk in stdout {
                await self?.handleStdoutData(chunk)
            }
        }
        Task { [weak self, stderr = transport.stderr] in
            for await chunk in stderr {
                await self?.handleStderrData(chunk)
            }
        }

        let settings = await settingsProvider()
        var initParamsDict = (try? JsonRpcCodec.encodeValue(
            PluginInitializeParams(
                apiVersion: PluginContract.supportedAPIVersion,
                host: hostInfo,
                paths: paths,
                settings: settings,
                config: manifest.config ?? [:]
            )
        ).objectValue) ?? [:]
        initParamsDict["pluginID"] = .string(id)

        do {
            let rawResult = try await callWithTimeout(
                method: "initialize",
                params: .object(initParamsDict),
                timeoutSeconds: 10.0,
                timeoutError: PluginError(code: .startTimeout, message: "\(name) timed out during startup.")
            )
            let initResult = try JsonRpcCodec.decodeValue(PluginInitializeResult.self, from: rawResult)
            self.initializeResult = initResult
            updateState(.running, status: lastStatusUpdate)
            return initResult
        } catch {
            await forceKillProcess()
            if let pluginErr = error as? PluginError, pluginErr.code == .startTimeout {
                updateState(.error(pluginErr.message), status: nil)
            }
            throw error
        }
    }

    func sendSettingsChanged(_ settings: [String: JSONValue]) {
        guard process?.isRunning == true, initializeResult != nil else { return }
        sendNotification(method: "settings/changed", params: .object(["settings": .object(settings)]))
    }

    func call(
        method: String,
        params: JSONValue,
        onProgress: (@Sendable (PluginProgress) async -> Void)? = nil,
        onPartialCandidates: (@Sendable ([Candidate]) async -> Void)? = nil
    ) async throws -> JSONValue {
        guard let transport, transport.process.isRunning else {
            throw PluginError(code: .pluginCrashed, message: "\(name) is not running.")
        }
        let reqIDNum = nextRequestID
        nextRequestID += 1
        let rpcID = JsonRpcID.int(reqIDNum)
        let key = rpcID.stringKey

        let envelope = JsonRpcEnvelope(id: rpcID, method: method, params: params)
        let lineData = try JsonRpcCodec.encodeLine(envelope)
        if rpcLoggingEnabled {
            emitLog(.rpc, "→ \(Self.logged(method, lineData))")
        }

        let cancelledFlag = CancellationBox()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled || cancelledFlag.isCancelled {
                    continuation.resume(throwing: PluginError(code: .cancelled, message: "Cancelled"))
                    return
                }
                pending[key] = PendingRequest(
                    continuation: continuation,
                    onProgress: onProgress,
                    onPartialCandidates: onPartialCandidates
                )
                do {
                    try transport.write(lineData)
                } catch {
                    if let removed = pending.removeValue(forKey: key) {
                        removed.continuation.resume(throwing: PluginError(code: .network, message: error.localizedDescription))
                    }
                }
            }
        } onCancel: {
            let needsSend = cancelledFlag.markCancelled()
            if needsSend {
                Task { await self.cancelRequest(rpcID: rpcID) }
            }
        }
    }

    private func callWithTimeout(
        method: String,
        params: JSONValue,
        timeoutSeconds: Double,
        timeoutError: PluginError
    ) async throws -> JSONValue {
        try await withThrowingTaskGroup(of: JSONValue.self) { group in
            group.addTask {
                try await self.call(method: method, params: params)
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
                throw timeoutError
            }
            guard let first = try await group.next() else {
                throw timeoutError
            }
            group.cancelAll()
            return first
        }
    }

    private func cancelRequest(rpcID: JsonRpcID) async {
        let key = rpcID.stringKey
        guard pending[key] != nil else { return }
        sendNotification(method: "$/cancelRequest", params: .object(["id": rpcID.jsonValue]))
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        if let entry = pending.removeValue(forKey: key) {
            entry.continuation.resume(throwing: PluginError(code: .cancelled, message: "Cancelled"))
        }
    }

    func shutdown(timeoutSeconds: Double) async {
        if let stopping { return await stopping.value }
        guard process != nil else { return }
        let task = Task {
            await self.stopProcess(timeoutSeconds: timeoutSeconds)
            self.stopping = nil
        }
        stopping = task
        await task.value
    }

    private func stopProcess(timeoutSeconds: Double) async {
        guard let proc = process else { return }
        intentionalShutdown = true
        if proc.isRunning && initializeResult != nil {
            _ = try? await callWithTimeout(
                method: "shutdown",
                params: .object([:]),
                timeoutSeconds: timeoutSeconds,
                timeoutError: PluginError(code: .startTimeout, message: "Shutdown timed out")
            )
            // Brief grace wait for process exit after responding to shutdown
            let deadline = Date().addingTimeInterval(0.3)
            while proc.isRunning && Date() < deadline {
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
        }
        await forceKillProcess()
        failAllPending(with: PluginError(code: .cancelled, message: "Plug-in stopped"))
        if case .error = processState {
            // Keep error state until explicitly restarted
        } else {
            updateState(.stopped, status: nil)
        }
    }

    private func forceKillProcess() async {
        transport?.stopReading()
        if let proc = process, proc.isRunning {
            proc.terminate()
            let deadline = Date().addingTimeInterval(0.5)
            while proc.isRunning && Date() < deadline {
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
        }
        closeTransport()
    }

    private func closeTransport() {
        transport?.close()
        transport = nil
        initializeResult = nil
    }

    /// A message as the log shows it, without what could hold a password or a session.
    private static func logged(_ method: String, _ line: Data) -> String {
        guard !["initialize", "settings/changed", "account/login"].contains(method) else { return "\(method) (contents hidden)" }
        return String(decoding: line, as: UTF8.self).trimmingCharacters(in: .newlines)
    }

    private func sendNotification(method: String, params: JSONValue) {
        guard let transport, transport.process.isRunning else { return }
        let envelope = JsonRpcEnvelope(method: method, params: params)
        guard let lineData = try? JsonRpcCodec.encodeLine(envelope) else { return }
        if rpcLoggingEnabled {
            emitLog(.rpc, "→ \(Self.logged(method, lineData))")
        }
        try? transport.write(lineData)
    }

    // MARK: - Incoming Stdout / Stderr

    private func handleStdoutData(_ data: Data) async {
        guard !data.isEmpty else { return }
        stdoutBuffer.append(data)

        // Scan only newly appended bytes so partial large frames stay O(N).
        while let nl = Self.findNewline(in: stdoutBuffer, from: &stdoutScanOffset) {
            if nl > pluginMaxLineBytes {
                await abortMessageTooLarge()
                return
            }
            var lineData = Data(stdoutBuffer[stdoutBuffer.startIndex..<nl])
            stdoutBuffer.removeSubrange(stdoutBuffer.startIndex...nl)
            stdoutScanOffset = 0
            if lineData.last == 0x0D { lineData.removeLast() }
            guard !lineData.isEmpty else { continue }
            await processStdoutLine(lineData)
        }

        if stdoutBuffer.count > pluginMaxLineBytes {
            await abortMessageTooLarge()
        }
    }

    private func abortMessageTooLarge() async {
        stdoutBuffer.removeAll(keepingCapacity: false)
        stdoutScanOffset = 0
        let err = PluginError(code: .messageTooLarge, message: "Plug-in sent a JSON-RPC message exceeding 16 MiB.")
        emitLog(.error, err.message)
        intentionalShutdown = true
        updateState(.error(err.message), status: nil)
        failAllPending(with: err)
        await forceKillProcess()
    }

    private func processStdoutLine(_ lineData: Data) async {
        let rawLine = String(decoding: lineData, as: UTF8.self)
        guard let envelope = try? JsonRpcCodec.decoder.decode(JsonRpcEnvelope.self, from: lineData) else {
            emitLog(.log, "[warning] non-JSON line on stdout: \(rawLine)")
            return
        }
        if rpcLoggingEnabled {
            emitLog(.rpc, "← \(rawLine)")
        }

        if let id = envelope.id {
            let key = id.stringKey
            guard let request = pending.removeValue(forKey: key) else { return }
            lastProgressPublish.removeValue(forKey: key)
            if let err = envelope.error {
                let code = err.data.flatMap { PluginErrorCode(rawValue: $0.code) } ?? .internal
                request.continuation.resume(
                    throwing: PluginError(
                        code: code,
                        message: err.message,
                        retryAfterSeconds: err.data?.retryAfterSeconds
                    )
                )
            } else {
                request.continuation.resume(returning: envelope.result ?? .object([:]))
            }
            return
        }

        if let method = envelope.method {
            await handleIncomingNotification(method: method, params: envelope.params)
        }
    }

    private func handleIncomingNotification(method: String, params: JSONValue?) async {
        switch method {
        case "$/log":
            if let logMsg = try? JsonRpcCodec.decodeValue(PluginLogMessage.self, from: params) {
                let kind: PluginLogEntry.Kind = logMsg.level == .error ? .error : .log
                emitLog(kind, "[\(logMsg.level.rawValue)] \(logMsg.message)")
            }
        case "$/status":
            if let status = try? JsonRpcCodec.decodeValue(PluginStatusUpdate.self, from: params) {
                lastStatusUpdate = status
                if status.state == .error, let msg = status.message, !msg.isEmpty {
                    emitLog(.error, msg)
                    updateState(.error(msg), status: status)
                } else {
                    updateState(.running, status: status)
                }
            }
        case "$/progress":
            if let progress = try? JsonRpcCodec.decodeValue(PluginProgress.self, from: params),
               let req = pending[progress.requestID],
               let onProgress = req.onProgress {
                let now = DispatchTime.now().uptimeNanoseconds
                let last = lastProgressPublish[progress.requestID] ?? 0
                let isDone = progress.total.map { progress.done >= $0 } ?? false
                if isDone || last == 0 || (now &- last) >= 500_000_000 {
                    lastProgressPublish[progress.requestID] = now
                    await onProgress(progress)
                }
            }
        case "resolver/candidates":
            if let note = try? JsonRpcCodec.decodeValue(ResolverCandidatesNotification.self, from: params),
               let req = pending[note.requestID],
               let onPartial = req.onPartialCandidates {
                await onPartial(note.candidates)
            }
        case "account/status":
            if let status = try? JsonRpcCodec.decodeValue(PluginAccountStatus.self, from: params) {
                onAccountStatus?(status)
            }
        default:
            break
        }
    }

    private func handleStderrData(_ data: Data) {
        guard !data.isEmpty else { return }
        stderrBuffer.append(data)
        while let nl = Self.findNewline(in: stderrBuffer, from: &stderrScanOffset) {
            var line = Data(stderrBuffer[stderrBuffer.startIndex..<nl])
            stderrBuffer.removeSubrange(stderrBuffer.startIndex...nl)
            stderrScanOffset = 0
            if line.last == 0x0D { line.removeLast() }
            let text = String(decoding: line, as: UTF8.self)
            if !text.isEmpty {
                emitLog(.stderr, text)
            }
        }
    }

    private static func findNewline(in data: Data, from offset: inout Int) -> Int? {
        let count = data.count
        guard offset < count else { return nil }
        let found: Int? = data.withUnsafeBytes { raw in
            guard let bytes = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return nil }
            for i in offset..<count where bytes[i] == 0x0A {
                return i
            }
            return nil
        }
        if let found { return found }
        offset = count
        return nil
    }

    private func handleTermination(of ended: Process, status: Int32) async {
        // Already replaced or cleared by a stop: not the plug-in in use.
        guard ended === process else { return }
        if !stderrBuffer.isEmpty {
            let text = String(decoding: stderrBuffer, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            stderrBuffer.removeAll()
            stderrScanOffset = 0
            if !text.isEmpty { emitLog(.stderr, text) }
        }
        closeTransport()

        if intentionalShutdown {
            intentionalShutdown = false
            failAllPending(with: PluginError(code: .cancelled, message: "Plug-in stopped"))
            if case .error = processState {
                // preserve explicit error
            } else {
                updateState(.stopped, status: nil)
            }
            return
        }

        let err = PluginError(
            code: .pluginCrashed,
            message: "\(name) exited unexpectedly (status \(status))."
        )
        emitLog(.error, err.message)
        failAllPending(with: err)

        let now = Date()
        crashTimestamps = crashTimestamps.filter { now.timeIntervalSince($0) <= 60.0 }
        crashTimestamps.append(now)
        if crashTimestamps.count >= 3 {
            let msg = "\(name) crashed 3 times in 60 seconds."
            updateState(.error(msg), status: nil)
        } else {
            updateState(.stopped, status: nil)
        }
    }

    private func failAllPending(with error: Error) {
        let items = pending
        pending.removeAll()
        lastProgressPublish.removeAll()
        for (_, req) in items {
            req.continuation.resume(throwing: error)
        }
    }

    private func updateState(_ state: ExternalPluginProcessState, status: PluginStatusUpdate?) {
        processState = state
        onStateChanged?(state, status)
    }

    private func emitLog(_ kind: PluginLogEntry.Kind, _ message: String) {
        onLogLine?(PluginLogEntry(kind: kind, text: message))
    }
}

private final class CancellationBox: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    /// Marks cancelled once. Returns `true` on the first transition from false -> true.
    func markCancelled() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if cancelled { return false }
        cancelled = true
        return true
    }
}

private extension JsonRpcID {
    var jsonValue: JSONValue {
        switch self {
        case .int(let i): .int(i)
        case .string(let s): .string(s)
        }
    }
}
