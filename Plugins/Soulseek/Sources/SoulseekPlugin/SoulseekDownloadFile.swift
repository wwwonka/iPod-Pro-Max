import Foundation
import PluginKit

/// Owns the local partial file and consumes the file connection from its resume offset.
struct SoulseekDownloadFile {
    private let partURL: URL
    private let existingSize: UInt64

    init(destinationDir: URL, remotePath: String) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: destinationDir, withIntermediateDirectories: true)

        let leafName = Self.leafFilename(from: remotePath)
        partURL = destinationDir.appendingPathComponent("\(leafName).part")
        var size: UInt64 = 0
        if fm.fileExists(atPath: partURL.path),
           let attrs = try? fm.attributesOfItem(atPath: partURL.path),
           let sz = attrs[.size] as? NSNumber {
            size = sz.uint64Value
        }
        existingSize = size
    }

    func receive(
        from fileStream: any SocketStream,
        prebuffered: Data,
        totalExpected: UInt64,
        onProgress: @escaping @Sendable (PluginProgress) async -> Void
    ) async throws -> URL {
        let fm = FileManager.default
        // Write 8-byte LE resume offset on the F connection and stream to `.part`
        do {
            if totalExpected > 0 && existingSize >= totalExpected {
                await fileStream.close()
                await onProgress(PluginProgress(done: Double(totalExpected), total: Double(totalExpected), message: "Complete"))
                return partURL
            }

            var offsetData = Data()
            offsetData.appendUInt64(existingSize)
            try await fileStream.write(offsetData, timeoutMs: 10_000)

            if !fm.fileExists(atPath: partURL.path) {
                _ = fm.createFile(atPath: partURL.path, contents: nil)
            }
            let handle = try FileHandle(forWritingTo: partURL)
            defer {
                try? handle.close()
                Task { await fileStream.close() }
            }
            if existingSize > 0 {
                try handle.seekToEnd()
            }

            var received = existingSize
            var buf = prebuffered

            if !buf.isEmpty {
                try handle.write(contentsOf: buf)
                received += UInt64(buf.count)
                buf.removeAll(keepingCapacity: false)
                await onProgress(PluginProgress(
                    done: Double(received),
                    total: totalExpected > 0 ? Double(totalExpected) : nil,
                    message: "Downloading…"
                ))
            }

            while totalExpected == 0 || received < totalExpected {
                try Task.checkCancellation()
                let chunk: Data
                do {
                    chunk = try await fileStream.read(maxBytes: 256 * 1024, timeoutMs: 25_000)
                } catch SocketError.closed {
                    break
                }
                if chunk.isEmpty { break }
                try handle.write(contentsOf: chunk)
                received += UInt64(chunk.count)
                await onProgress(PluginProgress(
                    done: Double(received),
                    total: totalExpected > 0 ? Double(totalExpected) : nil,
                    message: "Downloading…"
                ))
            }

            if totalExpected > 0 && received < totalExpected {
                throw PluginError(code: .network, message: "Peer disconnected before download completed.")
            }
            return partURL
        } catch is CancellationError {
            await fileStream.close()
            throw CancellationError()
        }
    }

    private static func leafFilename(from remotePath: String) -> String {
        let normalized = remotePath.replacingOccurrences(of: "\\", with: "/")
        let base = URL(fileURLWithPath: normalized).lastPathComponent
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_ "))
        let safe = base.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let str = String(safe).trimmingCharacters(in: .whitespacesAndNewlines)
        return str.isEmpty ? "soulseek-track" : str
    }
}
