import Foundation

/// The songs one sync downloads. Any song can be asked for or stopped on its own while the sync runs,
/// without touching the others.
public final class SubscriptionDownloads: @unchecked Sendable {
    /// A song to download now. One the user asked for goes ahead of those already waiting.
    struct Request: Sendable {
        var key: String
        var isUrgent: Bool
    }

    private enum Phase { case preparing, open, closed }

    private let lock = NSLock()
    private var phase = Phase.preparing
    private var continuation: AsyncStream<Request>.Continuation?
    private var unfinished: Set<String> = []
    private var work: [String: Task<Void, Never>] = [:]
    private var asked: Set<String> = []
    private var stopped: Set<String> = []
    /// Asked for again while the stopped attempt was still ending.
    private var again: Set<String> = []
    private var everythingIsStopped = false

    public static let defaultSimultaneousCount = 3
    public static let simultaneousCounts = 1...8

    public init() {}

    // MARK: For the user

    /// False once the sync has nothing left to download: another one has to be started.
    public func request(_ key: String) -> Bool {
        lock.withLock {
            switch phase {
            case .closed: return false
            case .preparing:
                asked.insert(key)
                stopped.remove(key)
            case .open:
                if unfinished.contains(key) {
                    if stopped.contains(key) { again.insert(key) }
                } else {
                    stopped.remove(key)
                    unfinished.insert(key)
                    continuation?.yield(Request(key: key, isUrgent: true))
                }
            }
            return true
        }
    }

    public func stop(_ key: String) {
        lock.withLock {
            asked.remove(key)
            again.remove(key)
            stopped.insert(key)
            return work[key]
        }?.cancel()
    }

    /// Stops every song that isn't here yet. False while the playlist is still being read.
    public func stopAll() -> Bool {
        let tasks: [Task<Void, Never>]? = lock.withLock {
            guard phase != .preparing else { return nil }
            everythingIsStopped = true
            again = []
            stopped.formUnion(unfinished)
            return Array(work.values)
        }
        tasks?.forEach { $0.cancel() }
        return tasks != nil
    }

    // MARK: For the sync

    var isStopped: Bool { lock.withLock { everythingIsStopped } }
    func isAsked(_ key: String) -> Bool { lock.withLock { asked.contains(key) } }
    func isStopped(_ key: String) -> Bool { lock.withLock { stopped.contains(key) } }

    /// The songs to download, then those asked for meanwhile. Ends when all of them are done.
    func open(_ keys: [String]) -> AsyncStream<Request> {
        let (stream, continuation) = AsyncStream.makeStream(of: Request.self)
        lock.withLock {
            // Asked for after the sync chose its songs.
            let all = keys + asked.subtracting(keys)
            unfinished = Set(all)
            guard !all.isEmpty else { phase = .closed; continuation.finish(); return }
            phase = .open
            self.continuation = continuation
            for key in all { continuation.yield(Request(key: key, isUrgent: asked.contains(key))) }
        }
        return stream
    }

    /// The sync is over, whichever way.
    func close() {
        lock.withLock { phase = .closed; continuation?.finish() }
    }

    /// Runs one song's download, which `stop` can cancel alone.
    func run(_ key: String, _ download: @escaping @Sendable () async -> Void) async {
        let task = Task(priority: .utility) { await download() }
        let isLate = lock.withLock { () -> Bool in
            work[key] = task
            return stopped.contains(key)
        }
        if isLate { task.cancel() }
        await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        lock.withLock {
            work[key] = nil
            if again.remove(key) != nil {
                stopped.remove(key)
                continuation?.yield(Request(key: key, isUrgent: true))
                return
            }
            unfinished.remove(key)
            if unfinished.isEmpty { phase = .closed; continuation?.finish() }
        }
    }
}

/// How many songs download at once, over all playlists. The user can change it at any time.
/// Places are given in the order they are reserved, whichever task gets to run first.
actor DownloadSlots {
    typealias Place = UUID

    private var limit: Int
    private var taken: Set<Place> = []
    private var waiting: [(place: Place, isUrgent: Bool)] = []
    private var arrivals: [Place: CheckedContinuation<Void, Error>] = [:]

    init(_ limit: Int) { self.limit = max(1, limit) }

    func setLimit(_ limit: Int) {
        self.limit = max(1, limit)
        fill()
    }

    /// An urgent one goes ahead of those that aren't. Every place must be given back.
    func reserve(urgent: Bool) -> Place {
        let place = Place()
        let index = urgent ? waiting.firstIndex { !$0.isUrgent } : nil
        waiting.insert((place, urgent), at: index ?? waiting.count)
        fill()
        return place
    }

    /// Returns when it is this place's turn.
    func turn(of place: Place) async throws {
        try Task.checkCancellation()
        if taken.contains(place) { return }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { arrivals[place] = $0 }
        } onCancel: {
            Task { await self.giveUp(place) }
        }
    }

    func giveBack(_ place: Place) {
        taken.remove(place)
        waiting.removeAll { $0.place == place }
        fill()
    }

    private func fill() {
        while taken.count < limit, !waiting.isEmpty {
            let next = waiting.removeFirst().place
            taken.insert(next)
            arrivals.removeValue(forKey: next)?.resume()
        }
    }

    private func giveUp(_ place: Place) {
        arrivals.removeValue(forKey: place)?.resume(throwing: CancellationError())
    }
}

/// Sends what changed at most twice a second, and always the last change.
final class ProgressPace: @unchecked Sendable {
    private let lock = NSLock()
    private var isFinished = false
    private var isDirty = false
    private var sending: Task<Void, Never>?
    private let interval: TimeInterval
    private let send: @Sendable () async -> Void

    init(interval: TimeInterval = 0.5, send: @escaping @Sendable () async -> Void) {
        self.interval = interval
        self.send = send
    }

    func changed() {
        lock.withLock {
            guard !isFinished else { return }
            isDirty = true
            guard sending == nil else { return }
            sending = Task(priority: .utility) { [weak self] in
                while let self, self.takeChange() {
                    await self.send()
                    try? await Task.sleep(nanoseconds: UInt64(self.interval * 1_000_000_000))
                }
            }
        }
    }

    private func takeChange() -> Bool {
        lock.withLock {
            guard isDirty, !isFinished else { sending = nil; return false }
            isDirty = false
            return true
        }
    }

    /// Nothing is sent after this returns.
    func finish() async {
        let last = lock.withLock { () -> Task<Void, Never>? in
            isFinished = true
            return sending
        }
        last?.cancel()
        await last?.value
    }
}
