/// Which items of a scrolling list fade in, and when; each platform only plays the answer
/// (`RevealMotion`). An item enters once per visit, when enough of it has come in from below. Anything
/// met another way (on arrival, going up, after a sort, a filter or a resize) is simply there.
///
/// Entrances stay in the lowest third of the viewport. The faster the list goes down, the less time an item
/// spends there and the shorter its entrance, down to none: above that third, everything can be read.
public struct ScrollRevealSession<Key: Hashable> {
    /// An item's vertical extent, in the same downward coordinates as the viewport.
    public struct Item {
        public let key: Key
        public let top: Double
        public let bottom: Double
        public init(_ key: Key, top: Double, bottom: Double) {
            self.key = key
            self.top = top
            self.bottom = bottom
        }
    }

    public struct Entrance: Equatable {
        public let key: Key
        /// Seconds, at most the full length.
        public let duration: Double
    }

    /// What to draw now. There is no queue: items crossing together enter together.
    public struct Changes: Equatable {
        /// Play the entrance.
        public var enter: [Entrance] = []
        /// Too little of it shows: keep it invisible, so that it doesn't flash before entering.
        public var wait: [Key] = []
        /// Visible at once, whatever was playing.
        public var show: [Key] = []
        public var isEmpty: Bool { enter.isEmpty && wait.isEmpty && show.isEmpty }
    }

    private let threshold: Double
    private let fullDuration: Double
    private let shortestDuration: Double
    private var seen: Set<Key> = []
    private var waiting: Set<Key> = []
    /// Items still entering, and when each is done.
    private var entering: [Key: Double] = [:]
    private var viewport: (top: Double, bottom: Double)?
    private var lastMove: Double?
    /// Going down, in viewports per second.
    private(set) var speed = 0.0

    /// The part of the viewport, from its lower edge, where items may still be entering.
    static var entranceZone: Double { 1.0 / 3 }
    /// Events closer than a frame count as one frame; after a longer pause, the list was at rest.
    private static var frame: Double { 1.0 / 120 }
    private static var pause: Double { 0.1 }

    /// `threshold` is the part of an item, from 0 to 1, that must show before it enters. An entrance that would
    /// last less than `shortestDuration` isn't worth playing.
    public init(threshold: Double, fullDuration: Double, shortestDuration: Double) {
        self.threshold = threshold
        self.fullDuration = fullDuration
        self.shortestDuration = shortestDuration
    }

    public func isWaiting(_ key: Key) -> Bool { waiting.contains(key) }

    /// The page was left: the next one starts with nothing seen.
    public mutating func beginVisit() {
        seen.removeAll(keepingCapacity: true)
        waiting.removeAll()
        viewport = nil
        stop()
    }

    private mutating func stop() {
        entering.removeAll()
        lastMove = nil
        speed = 0
    }

    /// The content or the size changed: what shows stays still and won't enter later.
    public mutating func settle(top: Double, bottom: Double, items: [Item]) {
        viewport = (top, bottom)
        waiting.removeAll()
        stop()
        for item in items { seen.insert(item.key) }
    }

    /// `items` are those touching the viewport, `time` any clock in seconds.
    public mutating func scroll(top: Double, bottom: Double, time: Double, items: [Item]) -> Changes {
        var changes = Changes()
        guard let last = viewport, abs((bottom - top) - (last.bottom - last.top)) < 0.5 else {
            settle(top: top, bottom: bottom, items: items)
            changes.show = items.map(\.key)
            return changes
        }
        guard top != last.top else { return changes }
        viewport = (top, bottom)
        let height = bottom - top
        measure((top - last.top) / height, at: time)
        let line = bottom - height * Self.entranceZone
        entering = entering.filter { $0.value > time }
        waiting.formIntersection(items.map(\.key))
        for item in items {
            if seen.contains(item.key) {
                // Carried out of the zone faster than expected.
                if item.top < line, entering.removeValue(forKey: item.key) != nil { changes.show.append(item.key) }
                continue
            }
            let shown = min(item.bottom, bottom) - max(item.top, top)
            let enough = shown >= (item.bottom - item.top) * threshold
            if !enough, item.bottom > bottom {
                if waiting.insert(item.key).inserted { changes.wait.append(item.key) }
                continue
            }
            seen.insert(item.key)
            waiting.remove(item.key)
            let duration = speed > 0 ? min(fullDuration, (item.top - line) / height / speed) : 0
            if enough, duration >= shortestDuration {
                entering[item.key] = time + duration
                changes.enter.append(Entrance(key: item.key, duration: duration))
            } else {
                changes.show.append(item.key)
            }
        }
        return changes
    }

    /// The list came to rest: an item left waiting at the edge enters now, however little of it shows.
    public mutating func rest() -> Changes {
        speed = 0
        lastMove = nil
        let keys = waiting
        waiting.removeAll()
        seen.formUnion(keys)
        return Changes(enter: keys.map { Entrance(key: $0, duration: fullDuration) })
    }

    /// Rises at once, so that a flick is met from its first frames, and eases down over a few events.
    private mutating func measure(_ distance: Double, at time: Double) {
        let elapsed = lastMove.map { time - $0 } ?? Self.pause
        lastMove = time
        let now = max(0, distance) / min(Self.pause, max(Self.frame, elapsed))
        speed = now >= speed || elapsed >= Self.pause || distance < 0 ? now : (now + speed) / 2
    }
}

/// One place of a song in a list: a playlist can hold the same song twice.
public struct SongOccurrence: Hashable, Sendable {
    public let id: String
    public let occurrence: Int

    public static func all(in rows: [TrackRow]) -> [SongOccurrence] {
        var counts: [String: Int] = [:]
        counts.reserveCapacity(rows.count)
        return rows.map { row in
            let id = row.subscriptionKey ?? row.id
            let occurrence = counts[id, default: 0]
            counts[id] = occurrence + 1
            return SongOccurrence(id: id, occurrence: occurrence)
        }
    }
}
