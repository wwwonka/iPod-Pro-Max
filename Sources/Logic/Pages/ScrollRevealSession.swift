/// Which items of a scrolling list fade in, and when; each platform only plays the answer
/// (`RevealMotion`). An item enters once per visit, when enough of it has come in from below. Anything
/// met another way (on arrival, going up, after a sort, a filter or a resize) is simply there.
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

    /// What to draw now. There is no queue: items crossing together enter together.
    public struct Changes: Equatable {
        /// Play the entrance.
        public var enter: [Key] = []
        /// Too little of it shows: keep it invisible, so that it doesn't flash before entering.
        public var wait: [Key] = []
        /// Visible at once.
        public var show: [Key] = []
        public var isEmpty: Bool { enter.isEmpty && wait.isEmpty && show.isEmpty }
    }

    private let threshold: Double
    private var seen: Set<Key> = []
    private var waiting: Set<Key> = []
    private var viewport: (top: Double, bottom: Double)?

    /// `threshold` is the part of an item, from 0 to 1, that must show before it enters.
    public init(threshold: Double) { self.threshold = threshold }

    public func isWaiting(_ key: Key) -> Bool { waiting.contains(key) }

    /// The page was left: the next one starts with nothing seen.
    public mutating func beginVisit() {
        seen.removeAll(keepingCapacity: true)
        waiting.removeAll()
        viewport = nil
    }

    /// The content or the size changed: what shows stays still and won't enter later.
    public mutating func settle(top: Double, bottom: Double, items: [Item]) {
        viewport = (top, bottom)
        waiting.removeAll()
        for item in items { seen.insert(item.key) }
    }

    /// `items` are those touching the viewport.
    public mutating func scroll(top: Double, bottom: Double, items: [Item]) -> Changes {
        var changes = Changes()
        guard let last = viewport, abs((bottom - top) - (last.bottom - last.top)) < 0.5 else {
            settle(top: top, bottom: bottom, items: items)
            changes.show = items.map(\.key)
            return changes
        }
        guard top != last.top else { return changes }
        viewport = (top, bottom)
        for item in items where !seen.contains(item.key) {
            let shown = min(item.bottom, bottom) - max(item.top, top)
            let enough = shown >= (item.bottom - item.top) * threshold
            if !enough, item.bottom > bottom {
                if waiting.insert(item.key).inserted { changes.wait.append(item.key) }
                continue
            }
            seen.insert(item.key)
            waiting.remove(item.key)
            if enough, top > last.top { changes.enter.append(item.key) } else { changes.show.append(item.key) }
        }
        return changes
    }

    /// Enters `keys` now, seen or not: something just added (a column, a pin) rather than scrolled to.
    public mutating func trigger(_ keys: [Key]) -> Changes {
        seen.formUnion(keys)
        waiting.subtract(keys)
        return Changes(enter: keys)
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
