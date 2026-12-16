import Foundation

/// Finger movement and page coordinates are in points. Positive travel advances along the rail.
public struct SidebarSwipeSession: Equatable, Sendable {
    public enum Axis: Equatable, Sendable {
        case undecided, horizontal, vertical
    }

    public static let axisDecisionDistance = 6.0
    public static let horizontalAxisSlope = 1.8
    public static let rubberBandMax = 16.0
    public static let rubberBandScale = 120.0
    public static let releaseShare = 0.25
    /// Six points per frame at 60 Hz, measured independently of the trackpad event rate.
    public static let flickSpeed = 360.0
    private static let flickLifetime = 0.08

    public private(set) var axis: Axis = .undecided
    public private(set) var consumesMomentum = false
    private var startX = 0.0
    private var startY = 0.0
    private var travel = 0.0
    private var velocity = 0.0
    private var lastSample: TimeInterval?
    private var origin = 0.0

    public init() {}

    public mutating func begin() {
        self = Self()
    }

    /// Wait for an axis before taking over an animation. Keep even the small signed deltas
    /// used to decide it, and sample the visible position only at the moment of takeover.
    @discardableResult
    public mutating func move(dx: Double, dy: Double, time: TimeInterval, position: @autoclosure () -> Double) -> Bool {
        guard axis != .vertical else { return false }
        let interval = lastSample.map { time - $0 } ?? 0
        velocity = dx / (interval > 0 ? interval : 1.0 / 60)
        lastSample = time
        travel += dx
        if axis == .undecided {
            startX += abs(dx)
            startY += abs(dy)
            guard startX + startY >= Self.axisDecisionDistance else { return false }
            axis = startX > startY * Self.horizontalAxisSlope ? .horizontal : .vertical
            guard axis == .horizontal else { return false }
            origin = position()
            consumesMomentum = true
        }
        return true
    }

    /// A new gesture can catch a spring between pages, including past either outside edge.
    public func position(width: Double, count: Int) -> Double {
        let end = Double(count - 1) * width
        let edge = min(max(origin, 0), end)
        let stretch = min(max((origin - edge) / Self.rubberBandMax, -0.999), 0.999)
        let raw = edge + atanh(stretch) * Self.rubberBandScale + travel
        let bounded = min(max(raw, 0), end)
        return bounded + Self.rubberBandMax * tanh((raw - bounded) / Self.rubberBandScale)
    }

    /// Keep both partially visible pages, plus all pages crossed on the way to a snap.
    public static func pageRange(at x: Double, width: Double, count: Int, through target: Int? = nil) -> ClosedRange<Int> {
        let fraction = min(max(x / width, 0), Double(count - 1))
        let lower = Int(floor(fraction))
        let upper = Int(ceil(fraction))
        return min(lower, target ?? lower)...max(upper, target ?? upper)
    }

    /// Count each deliberate flick from the previous destination, even if its spring has
    /// barely started. A longer drag can pass through any number of intermediate pages.
    public mutating func finish(from page: Int, width: Double, count: Int, time: TimeInterval, cancelled: Bool) -> Int {
        defer {
            let horizontal = axis == .horizontal
            begin()
            consumesMomentum = horizontal
        }
        guard !cancelled, axis == .horizontal, travel != 0 else { return page }
        let distance = position(width: width, count: count) / width - Double(page)
        let direction = travel.sign == .minus ? -1 : 1
        let recent = lastSample.map { time - $0 <= Self.flickLifetime } ?? false
        let advance = abs(travel) >= width * Self.releaseShare
            || (recent && velocity * Double(direction) >= Self.flickSpeed)
        guard advance else { return page }
        let steps = max(1, Int(floor(distance * Double(direction) + 1 - Self.releaseShare)))
        return min(max(0, page + direction * steps), count - 1)
    }
}
