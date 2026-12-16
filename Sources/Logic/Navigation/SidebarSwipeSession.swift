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

    /// Where the strip may travel during a gesture counted from `page`: one page either way,
    /// inside the rail. A spring caught farther out keeps its place, so nothing jumps.
    public func bounds(width: Double, count: Int, page: Int) -> ClosedRange<Double> {
        var low = max(0, Double(page - 1) * width)
        var high = min(Double(count - 1) * width, Double(page + 1) * width)
        if origin < low - Self.rubberBandMax { low = origin }
        if origin > high + Self.rubberBandMax { high = origin }
        return low...max(low, high)
    }

    /// The strip's offset under the fingers, resisting past the bounds. A new gesture can
    /// catch a spring between pages, including past either edge. Travel far beyond a bound
    /// is forgotten, so reversing the fingers answers at once.
    public mutating func position(width: Double, count: Int, page: Int) -> Double {
        let range = bounds(width: width, count: count, page: page)
        let edge = min(max(origin, range.lowerBound), range.upperBound)
        let stretch = min(max((origin - edge) / Self.rubberBandMax, -0.999), 0.999)
        let start = edge + atanh(stretch) * Self.rubberBandScale
        let raw = min(max(start + travel, min(range.lowerBound - Self.rubberBandScale, start)),
                      max(range.upperBound + Self.rubberBandScale, start))
        travel = raw - start
        let bounded = min(max(raw, range.lowerBound), range.upperBound)
        return bounded + Self.rubberBandMax * tanh((raw - bounded) / Self.rubberBandScale)
    }

    /// Keep both partially visible pages, plus all pages crossed on the way to a snap.
    /// `within` leaves the elastic band past a gesture's bounds empty: no page is made for it.
    public static func pageRange(at x: Double, width: Double, count: Int, through target: Int? = nil,
                                 within bounds: ClosedRange<Double>? = nil) -> ClosedRange<Int> {
        let shown = bounds.map { min(max(x, $0.lowerBound), $0.upperBound) } ?? x
        let fraction = min(max(shown / width, 0), Double(count - 1))
        let lower = Int(floor(fraction))
        let upper = Int(ceil(fraction))
        return min(lower, target ?? lower)...max(upper, target ?? upper)
    }

    /// Count at most one page turn per gesture from `page`, even on a fast or wide drag.
    /// A new gesture can interrupt the spring and turn one more page from that destination.
    public mutating func finish(from page: Int, width: Double, count: Int, time: TimeInterval, cancelled: Bool) -> Int {
        defer {
            let horizontal = axis == .horizontal
            begin()
            consumesMomentum = horizontal
        }
        guard !cancelled, axis == .horizontal, travel != 0 else { return page }
        let direction = travel.sign == .minus ? -1 : 1
        let recent = lastSample.map { time - $0 <= Self.flickLifetime } ?? false
        let advance = abs(travel) >= width * Self.releaseShare
            || (recent && velocity * Double(direction) >= Self.flickSpeed)
        guard advance else { return page }
        return min(max(0, page + direction), max(0, count - 1))
    }
}
