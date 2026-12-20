import Foundation

/// Travel and page coordinates are in points. Positive travel advances along the rail: pages sit
/// left to right like Launchpad's, the next one on the right. Each platform signs its scroll
/// deltas so that the user's scrolling preference is respected.
public struct SidebarSwipeSession: Equatable, Sendable {
    public enum Axis: Equatable, Sendable {
        case undecided, horizontal, vertical
    }

    public static let axisDecisionDistance = 6.0
    public static let horizontalAxisSlope = 1.8
    public static let rubberBandMax = 16.0
    public static let rubberBandScale = 120.0
    /// Nothing is decided before the fingers lift. A slow drag only previews the neighbour, and turns
    /// the page past this share of it.
    public static let releaseShare = 0.6
    /// A flick turns it sooner: at least this share of a page, and this fast (points per second) over
    /// the gesture's last moments. One event alone says nothing: two may come a millisecond apart.
    public static let flickShare = 0.2
    public static let flickSpeed = 700.0
    /// Those last moments; a pause as long before the release is no flick.
    private static let flickWindow = 0.08
    /// The fastest the strip is seen to go, in pages per second: under it the strip is under the
    /// fingers, and a page never goes by in less than the shortest time it can be seen passing.
    public static let shownSpeed = 5.0
    /// The time one event may stand for, whatever the pause before it.
    private static let longestSample = 1.0 / 30

    public private(set) var axis: Axis = .undecided
    public private(set) var consumesMomentum = false
    private var startX = 0.0
    private var startY = 0.0
    private var travel = 0.0
    private var drift = 0.0
    /// The flick window's samples, after one that only says when it starts.
    private var samples: [Sample] = []
    private struct Sample: Equatable { var time: TimeInterval, dx: Double }
    private var lastSample: TimeInterval?
    private var origin = 0.0
    private var shown: Double?
    /// How far, in pages, the strip may still go to catch up with the fingers.
    private var allowance = 0.0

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
        // The fingers landing start the clock; a gesture first heard of already moving gets one sample's time.
        if samples.isEmpty, dx != 0 { samples = [Sample(time: time - 1.0 / 60, dx: 0)] }
        samples.append(Sample(time: time, dx: dx))
        while samples.count > 2, samples[1].time <= time - Self.flickWindow { samples.removeFirst() }
        // Capped as a whole too: the small moves before the axis is known save nothing up for a burst.
        allowance = min(allowance + (lastSample == nil ? 1.0 / 60 : max(interval, 0)) * Self.shownSpeed,
                        Self.longestSample * Self.shownSpeed)
        lastSample = time
        travel += dx
        drift += dy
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

    /// `position`, for the screen: a burst that would cross a page at once is held back, and the release
    /// goes on from there. Only what is seen: `finish` judges the fingers' own travel.
    public mutating func shownPosition(width: Double, count: Int, page: Int) -> Double {
        let wanted = position(width: width, count: count, page: page)
        let from = shown ?? origin, reach = allowance * width
        allowance = 0
        let next = min(max(wanted, from - reach), from + reach)
        shown = next
        return next
    }

    /// Where page `index` is drawn when the rail is at `x`: positive is to the right.
    public static func pageOffset(_ index: Int, at x: Double, width: Double) -> Double {
        Double(index) * width - x
    }

    /// How much of the rail's highlight page `index` has when the strip is at `position`, in pages:
    /// what it shows of itself. The two pages in view share all of it, and no third one has any.
    public static func highlight(of index: Int, at position: Double, count: Int) -> Double {
        let shown = min(max(position, 0), Double(max(count - 1, 0)))
        return max(0, 1 - abs(shown - Double(index)))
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

    /// Points per second over the flick window, signed.
    private var velocity: Double {
        guard let first = samples.first, let last = samples.last else { return 0 }
        let elapsed = min(max(last.time - first.time, 1.0 / 60), Self.flickWindow)
        return samples.dropFirst().reduce(0) { $0 + $1.dx } / elapsed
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
        // As sideways as a whole as it was to take the strip: a diagonal that bent away goes back.
        guard abs(travel) > abs(drift) * Self.horizontalAxisSlope else { return page }
        let recent = lastSample.map { time - $0 <= Self.flickWindow } ?? false
        let speed = recent ? velocity * Double(direction) : 0
        // Thrown back toward the start, even from far, it goes back.
        guard speed > -Self.flickSpeed,
              abs(travel) >= width * Self.releaseShare || (abs(travel) >= width * Self.flickShare && speed >= Self.flickSpeed)
        else { return page }
        return min(max(0, page + direction), max(0, count - 1))
    }
}
