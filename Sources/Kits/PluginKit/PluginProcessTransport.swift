import Foundation

/// Owns the process and pipes for a single launch. The session decides when to restart it.
final class PluginProcessTransport {
    let process = Process()
    let stdout: AsyncStream<Data>
    let stderr: AsyncStream<Data>

    private let stdinHandle: FileHandle
    private let stdoutHandle: FileHandle
    private let stderrHandle: FileHandle
    private let stdoutContinuation: AsyncStream<Data>.Continuation
    private let stderrContinuation: AsyncStream<Data>.Continuation

    init(
        executableURL: URL,
        rootURL: URL,
        onTermination: @escaping @Sendable (Process, Int32) -> Void
    ) throws {
        let proc = process
        proc.executableURL = executableURL
        proc.currentDirectoryURL = rootURL
        var env = ProcessInfo.processInfo.environment
        #if os(Windows)
        if let appDir = Bundle.main.executableURL?.deletingLastPathComponent().path {
            let existing = env["PATH"] ?? ""
            env["PATH"] = existing.isEmpty ? appDir : "\(appDir);\(existing)"
        }
        #endif
        proc.environment = env

        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        let (outStream, outCont) = AsyncStream<Data>.makeStream()
        let (errStream, errCont) = AsyncStream<Data>.makeStream()
        stdout = outStream
        stderr = errStream
        stdinHandle = inPipe.fileHandleForWriting
        stdoutHandle = outPipe.fileHandleForReading
        stderrHandle = errPipe.fileHandleForReading
        stdoutContinuation = outCont
        stderrContinuation = errCont

        outPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                outCont.finish()
                return
            }
            outCont.yield(data)
        }
        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                errCont.finish()
                return
            }
            errCont.yield(data)
        }
        proc.terminationHandler = { p in
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            outCont.finish()
            errCont.finish()
            onTermination(p, p.terminationStatus)
        }

        do {
            try proc.run()
        } catch {
            stopReading()
            throw error
        }
    }

    func write(_ data: Data) throws {
        if #available(macOS 10.15.4, *) {
            try stdinHandle.write(contentsOf: data)
        } else {
            stdinHandle.write(data)
        }
    }

    func stopReading() {
        stdoutHandle.readabilityHandler = nil
        stderrHandle.readabilityHandler = nil
        stdoutContinuation.finish()
        stderrContinuation.finish()
    }

    func close() {
        stopReading()
        try? stdinHandle.close()
        try? stdoutHandle.close()
        try? stderrHandle.close()
    }
}
