import Foundation

/// One pinch. Native magnify events supply incremental deltas, not a cumulative scale.
public struct AlbumGridZoom {
    /// Keep the same point on the same cover when its row changes. A vertical grid
    /// can only compensate along Y. The viewport may start above zero under a toolbar.
    public struct Anchor {
        public fileprivate(set) var item: Int
        private let fraction: Double
        private let viewportY: Double

        /// The gesture began with the grid resting at its top: it stays there while the cover is in
        /// the first row, so that row never slides under the bar above.
        private let atTop: Bool

        public init(item: Int, pointerY: Double, originY: Double, coverY: Double, height: Double,
                    atTop: Bool = false) {
            self.atTop = atTop
            self.item = item
            let offset = min(max(0, pointerY - coverY), height)
            fraction = offset / max(1, height)
            viewportY = coverY + offset - originY
        }

        public func origin(coverY: Double, height: Double, firstRow: Bool = false, limits: ClosedRange<Double>) -> Double {
            if atTop && firstRow { return limits.lowerBound }
            let target = coverY + height * fraction - viewportY
            return min(limits.upperBound, max(limits.lowerBound, target))
        }
    }

    public private(set) var anchor: Anchor?
    private var initialSize: Double?
    private var pendingSize = 0.0
    public var active: Bool { initialSize != nil }

    public private(set) var interrupted = false

    public init() {}

    /// A changed event can reach a different grid than the one that saw began.
    /// Legacy phase-less input may start a pinch, but never resume an interrupted one.
    public enum Phase { case began, changed, unphased, ended, cancelled }

    public func acceptsDelta(_ phase: Phase) -> Bool {
        switch phase {
        case .began: true
        case .changed, .ended: active
        case .unphased: !interrupted
        case .cancelled: false
        }
    }

    /// When the next size may be laid out: once per display refresh, and never right behind a layout
    /// that took longer than one, so that events waiting meanwhile merge into the latest size.
    public static func nextStep(started: Double, ended: Double, refresh: Double) -> Double {
        max(started + refresh, ended + 0.002)
    }

    public enum ScrollAction { case forward, ignoreMomentum, interrupt }

    public func scrollAction(momentum: Bool) -> ScrollAction {
        guard active else { return .forward }
        return momentum ? .ignoreMomentum : .interrupt
    }

    public mutating func begin(size: Double, anchor: Anchor?) {
        interrupted = false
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
    public mutating func finish(displayedSize: Double, interrupted: Bool = false) -> Double? {
        let ignoreRemainder = interrupted && (active || self.interrupted)
        defer {
            self = Self()
            self.interrupted = ignoreRemainder
        }
        guard let initialSize, initialSize != displayedSize else { return nil }
        return displayedSize
    }
}
