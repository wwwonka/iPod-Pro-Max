import Foundation
#if os(Windows)
import WinSDK
#elseif canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// Cancellation-safe subprocess runner (`YTD-5`).
enum ProcessRunner {
    typealias Execute = @Sendable (URL, [String], (@Sendable (String) -> Void)?) async throws -> Output

    struct Output: Sendable {
        var exitCode: Int32
        var stdout: String
        var stderr: String
    }

    private final class StateBox: @unchecked Sendable {
        private let lock = NSLock()
        private var stdoutData = Data()
        private var stderrData = Data()
        private var lineBuffer = Data()
        private var process: Process?
        private var cancelled = false

        var isCancelled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return cancelled
        }

        func setProcess(_ proc: Process) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if cancelled { return false }
            process = proc
            return true
        }

        func appendStdout(_ chunk: Data, onLine: (@Sendable (String) -> Void)?) {
            var completeLines: [String] = []
            lock.lock()
            stdoutData.append(chunk)
            if onLine != nil {
                lineBuffer.append(chunk)
                while let idx = lineBuffer.firstIndex(of: 0x0A) {
                    let slice = lineBuffer[lineBuffer.startIndex..<idx]
                    lineBuffer.removeSubrange(lineBuffer.startIndex...idx)
                    if let s = String(data: slice, encoding: .utf8) {
                        completeLines.append(s.trimmingCharacters(in: CharacterSet(charactersIn: "\r")))
                    }
                }
            }
            lock.unlock()
            if let onLine {
                for line in completeLines where !line.isEmpty {
                    onLine(line)
                }
            }
        }

        func appendStderr(_ chunk: Data) {
            lock.lock()
            stderrData.append(chunk)
            lock.unlock()
        }

        func cancelAndTerminate() {
            lock.lock()
            cancelled = true
            let proc = process
            lock.unlock()
            guard let proc, proc.isRunning else { return }
            proc.terminate()
            #if !os(Windows)
            let pid = proc.processIdentifier
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2.0) {
                if proc.isRunning {
                    kill(pid, SIGKILL)
                }
            }
            #endif
        }

        func snapshot() -> (stdout: String, stderr: String) {
            lock.lock()
            defer { lock.unlock() }
            return (
                String(data: stdoutData, encoding: .utf8) ?? "",
                String(data: stderrData, encoding: .utf8) ?? ""
            )
        }
    }

    static func run(
        executable: URL,
        arguments: [String],
        onStdoutLine: (@Sendable (String) -> Void)? = nil
    ) async throws -> Output {
        try Task.checkCancellation()
        let box = StateBox()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    let proc = Process()
                    proc.executableURL = executable
                    proc.arguments = arguments
                    proc.standardOutput = stdoutPipe
                    proc.standardError = stderrPipe
                    proc.standardInput = FileHandle.nullDevice

                    guard box.setProcess(proc) else {
                        continuation.resume(throwing: CancellationError())
                        return
                    }

                    let group = DispatchGroup()
                    group.enter()
                    DispatchQueue.global(qos: .utility).async {
                        let fh = stdoutPipe.fileHandleForReading
                        while true {
                            let chunk = fh.availableData
                            if chunk.isEmpty { break }
                            box.appendStdout(chunk, onLine: onStdoutLine)
                        }
                        group.leave()
                    }

                    group.enter()
                    DispatchQueue.global(qos: .utility).async {
                        let fh = stderrPipe.fileHandleForReading
                        while true {
                            let chunk = fh.availableData
                            if chunk.isEmpty { break }
                            box.appendStderr(chunk)
                        }
                        group.leave()
                    }

                    do {
                        try proc.run()
                    } catch {
                        try? stdoutPipe.fileHandleForWriting.close()
                        try? stderrPipe.fileHandleForWriting.close()
                        continuation.resume(throwing: error)
                        return
                    }

                    proc.waitUntilExit()
                    group.wait()

                    if box.isCancelled || Task.isCancelled {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    let snap = box.snapshot()
                    continuation.resume(returning: Output(
                        exitCode: proc.terminationStatus,
                        stdout: snap.stdout,
                        stderr: snap.stderr
                    ))
                }
            }
        } onCancel: {
            box.cancelAndTerminate()
        }
    }
}
