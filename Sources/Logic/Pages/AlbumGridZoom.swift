import Foundation

/// One pinch. Native magnify events supply incremental deltas, not a cumulative scale.
public struct AlbumGridZoom {
    /// Keep the same point on the same cover when its row changes. A vertical grid
    /// can only compensate along Y. The viewport may start above zero under a toolbar.
    public struct Anchor {
        public fileprivate(set) var item: Int
        private let fraction: Double
        private let viewportY: Double

        public init(item: Int, pointerY: Double, originY: Double, coverY: Double, height: Double) {
            self.item = item
            let offset = min(max(0, pointerY - coverY), height)
            fraction = offset / max(1, height)
            viewportY = coverY + offset - originY
        }

        public func origin(coverY: Double, height: Double, limits: ClosedRange<Double>) -> Double {
            let target = coverY + height * fraction - viewportY
            return min(limits.upperBound, max(limits.lowerBound, target))
        }
    }

    public private(set) var anchor: Anchor?
    private var initialSize: Double?
    private var pendingSize = 0.0
    public var active: Bool { initialSize != nil }

    public init() {}

    public mutating func begin(size: Double, anchor: Anchor?) {
        initialSize = size
        pendingSize = size
        self.anchor = anchor
    }

    /// A filter or library refresh can move or remove the anchored album mid-pinch.
    public mutating func relocateAnchor(to item: Int?) {
        if let item { anchor?.item = item } else { anchor = nil }
    }

    /// Exponential scaling makes splitting a movement into smaller events equivalent.
    /// Clamp the accumulator itself so reversing at a limit responds immediately.
    public mutating func advance(delta: Double, speed: Double, limits: ClosedRange<Double>) -> Double? {
        guard active, delta.isFinite else { return nil }
        pendingSize = min(limits.upperBound, max(limits.lowerBound, pendingSize * exp(delta * speed)))
        return pendingSize
    }

    /// Both cancellation and normal completion keep the last displayed size, which
    /// may already have been flushed to portable preferences during the gesture.
    public mutating func finish(displayedSize: Double) -> Double? {
        defer { self = Self() }
        guard let initialSize, initialSize != displayedSize else { return nil }
        return displayedSize
    }
}
