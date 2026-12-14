import Foundation

/// Gesture state machine and displacement math for a two-finger horizontal sidebar section swipe.
public struct SidebarSwipeSession: Equatable, Sendable {
    public enum Axis: Equatable, Sendable {
        case undecided, horizontal, vertical
    }

    public static let axisDecisionDistance = 6.0
    public static let horizontalAxisSlope = 1.8
    public static let travelResistance = 0.85
    public static let rubberBandMax = 16.0
    public static let rubberBandScale = 120.0
    public static let rubberBandProgressScale = 110.0
    public static let snapShare = 0.38
    public static let releaseShare = 0.25
    public static let flickSpeed = 12.0

    public private(set) var axis: Axis = .undecided
    public private(set) var travel: Double = 0
    public private(set) var lastFingerDX: Double = 0
    private var startX: Double = 0
    private var startY: Double = 0

    public init() {}

    public mutating func begin(currentOffset: Double, isSwapping: Bool) {
        axis = .undecided
        startX = 0
        startY = 0
        // A new swipe during a page's arrival picks it up where it is (fast flipping).
        travel = isSwapping ? 0 : currentOffset / Self.travelResistance
    }

    public mutating func resetAxis() {
        axis = .undecided
    }

    /// Accumulates initial delta magnitudes and locks the gesture axis once clear movement begins.
    @discardableResult
    public mutating func trackAxis(absDeltaX: Double, absDeltaY: Double) -> (axis: Axis, becameHorizontal: Bool) {
        guard axis == .undecided else { return (axis, false) }
        startX += absDeltaX
        startY += absDeltaY
        guard startX + startY >= Self.axisDecisionDistance else { return (axis, false) }
        axis = startX > startY * Self.horizontalAxisSlope ? .horizontal : .vertical
        return (axis, axis == .horizontal)
    }

    public mutating func addTravel(_ fingerDX: Double) {
        travel += fingerDX
        lastFingerDX = fingerDX
    }

    public var step: Int { travel > 0 ? 1 : -1 }

    public func offset(width: Double, hasTarget: Bool) -> Double {
        if hasTarget {
            return max(-width, min(width, travel * Self.travelResistance))
        }
        return Self.rubberBandMax * tanh(travel / Self.rubberBandScale)
    }

    public func railProgress(offset: Double, width: Double, hasTarget: Bool) -> Double {
        hasTarget ? abs(offset) / width : min(abs(travel) / Self.rubberBandProgressScale, 1)
    }

    public func snapProgress(offset: Double, width: Double) -> Double {
        min(abs(offset) / (width * Self.snapShare), 1)
    }

    public func shouldSnap(offset: Double, width: Double, direction: Double, hasTarget: Bool) -> Bool {
        guard hasTarget, offset * direction > 0 else { return false }
        return abs(offset) >= width * Self.releaseShare || lastFingerDX * direction >= Self.flickSpeed / 2
    }
}
