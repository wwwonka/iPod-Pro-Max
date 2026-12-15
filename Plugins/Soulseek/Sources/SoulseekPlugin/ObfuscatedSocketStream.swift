import Foundation

/// Transparent ROTATED obfuscation adapter over `SocketStream` for obfuscated peers.
final class ObfuscatedSocketStream: SocketStream, @unchecked Sendable {
    private let inner: any SocketStream
    private var readBuf = Data()
    private var plainQueue = Data()

    init(inner: any SocketStream) {
        self.inner = inner
    }

    func read(maxBytes: Int, timeoutMs: Int32) async throws -> Data {
        if !plainQueue.isEmpty {
            let chunk = Data(plainQueue.prefix(maxBytes))
            plainQueue.removeFirst(chunk.count)
            return chunk
        }
        while plainQueue.isEmpty {
            let raw = try await inner.read(maxBytes: 65536, timeoutMs: timeoutMs)
            readBuf.append(raw)
            while let decoded = try ObfuscationCodec.decodeMessage(from: readBuf) {
                readBuf.removeFirst(decoded.bytesConsumed)
                plainQueue.append(MessageBuilder.wrapMessage(decoded.payload))
            }
        }
        let out = Data(plainQueue.prefix(maxBytes))
        plainQueue.removeFirst(out.count)
        return out
    }

    func readExact(count: Int, timeoutMs: Int32) async throws -> Data {
        var acc = Data()
        while acc.count < count {
            acc.append(try await read(maxBytes: count - acc.count, timeoutMs: timeoutMs))
        }
        return acc
    }

    func write(_ data: Data, timeoutMs: Int32) async throws {
        let wire = ObfuscationCodec.encodeMessage(payload: data.count > 4 ? Data(data.dropFirst(4)) : data)
        try await inner.write(wire, timeoutMs: timeoutMs)
    }

    func pushBack(_ data: Data) async {
        guard !data.isEmpty else { return }
        plainQueue.insert(contentsOf: data, at: 0)
    }

    func close() async {
        await inner.close()
    }
}
