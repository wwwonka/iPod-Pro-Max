/// A column dragged along the list's header, platform-neutral: where it may go, which neighbors
/// make room for it and where it lands. Nothing is reordered before the drop; the native table
/// only shifts its titles and cells by `offsets`.
public struct TrackColumnDrag: Equatable, Sendable {
    /// A visible movable column, where the list shows it.
    public struct Slot: Equatable, Sendable {
        public let id: String
        public let minX: Double
        public let width: Double
        var midX: Double { minX + width / 2 }
        var maxX: Double { minX + width }

        public init(id: String, minX: Double, width: Double) {
            self.id = id
            self.minX = minX
            self.width = width
        }
    }

    /// A shorter movement is still a click.
    public static let threshold = 4.0

    public let slots: [Slot]
    public let source: Int
    public private(set) var offset = 0.0

    /// `slots` side by side, in display order. Nil when `id` isn't one of them.
    public init?(_ id: String, in slots: [Slot]) {
        guard let source = slots.firstIndex(where: { $0.id == id }) else { return nil }
        self.slots = slots
        self.source = source
    }

    /// Follows the pointer, `distance` from where it was pressed, between the fixed columns.
    public mutating func move(by distance: Double) {
        let column = slots[source]
        offset = min(slots[slots.count - 1].maxX - column.maxX, max(slots[0].minX - column.minX, distance))
    }

    /// The place it would take: past every neighbor whose center its leading side has crossed.
    public var target: Int {
        let column = slots[source]
        let passed = slots[(source + 1)...].prefix { column.maxX + offset > $0.midX }.count
        let reached = slots[..<source].reversed().prefix { column.minX + offset < $0.midX }.count
        return source + passed - reached
    }

    /// How far each column is drawn from its own place.
    public var offsets: [String: Double] {
        let target = target, width = slots[source].width
        var result: [String: Double] = [:]
        for (index, slot) in slots.enumerated() {
            if index == source { result[slot.id] = offset }
            else if index > source, index <= target { result[slot.id] = -width }
            else if index < source, index >= target { result[slot.id] = width }
            else { result[slot.id] = 0 }
        }
        return result
    }

    /// The column at the start of the list while dragging.
    public var leading: String {
        guard target != source else { return slots[0].id }
        return target == 0 ? slots[source].id : slots[source == 0 ? 1 : 0].id
    }

    public enum Landing: Equatable, Sendable {
        case unchanged
        /// Just left of this column, or last when nil.
        case before(String?)
    }

    public var landing: Landing {
        let target = target
        guard target != source else { return .unchanged }
        let next = target > source ? target + 1 : target
        return .before(slots.indices.contains(next) ? slots[next].id : nil)
    }
}
