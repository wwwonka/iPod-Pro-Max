/// Tracks upload slots and the FIFO queue reported to requesting peers.
struct SoulseekUploadQueue {
    struct Request {
        let username: String
        let filename: String
        let session: PeerSession
    }

    private var slots = 2
    private var pending: [Request] = []
    private(set) var activeCount = 0
    var hasSlot: Bool { activeCount < slots }

    mutating func setSlotLimit(_ limit: Int) {
        slots = max(1, limit)
    }

    mutating func enqueue(_ request: Request) -> UInt32 {
        if let existing = position(username: request.username, filename: request.filename) {
            return existing
        }
        pending.append(request)
        return UInt32(pending.count)
    }

    func position(username: String, filename: String) -> UInt32? {
        pending.firstIndex { $0.username == username && $0.filename == filename }.map { UInt32($0 + 1) }
    }

    mutating func takeNext() -> Request? {
        guard hasSlot, !pending.isEmpty else { return nil }
        return pending.removeFirst()
    }

    mutating func removeQueuedRequests() {
        pending.removeAll()
    }

    mutating func startUpload() {
        activeCount += 1
    }

    mutating func finishUpload() {
        activeCount = max(0, activeCount - 1)
    }
}
