import Foundation

/// Owns the message stream and frame buffer for one peer connection.
public actor PeerSession {
    public let username: String
    private let stream: any SocketStream
    private var buffer: Data
    private var readTask: Task<Void, Never>?
    private var closed = false

    public var isOpen: Bool { !closed }

    public init(username: String, stream: any SocketStream, initialBuffer: Data) {
        self.username = username
        self.stream = stream
        self.buffer = initialBuffer
    }

    public func send(_ data: Data) async throws {
        guard !closed else { throw SocketError.closed }
        try await stream.write(data, timeoutMs: 15_000)
    }

    public func close() async {
        guard !closed else { return }
        closed = true
        readTask?.cancel()
        readTask = nil
        await stream.close()
    }

    func startReading(client: SoulseekClient) {
        guard readTask == nil else { return }
        readTask = Task { [weak client] in
            while !Task.isCancelled && !closed {
                while let frame = MessageParser.parseInitOrPeerFrame(from: buffer, handshakeComplete: true) {
                    buffer.removeFirst(frame.consumed)
                    if !frame.isInit {
                        await client?.handlePeerMessage(from: username, code: frame.peerCode, payload: frame.payload, session: self)
                    }
                }
                do {
                    let chunk = try await stream.read(maxBytes: 65536, timeoutMs: 0)
                    buffer.append(chunk)
                } catch {
                    await close()
                    break
                }
            }
        }
    }
}
