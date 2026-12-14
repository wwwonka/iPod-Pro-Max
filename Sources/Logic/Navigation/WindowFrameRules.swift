import Foundation

public struct WindowRect: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var minX: Double { x }
    public var minY: Double { y }
    public var maxX: Double { x + width }
    public var maxY: Double { y + height }

    public func intersects(_ other: WindowRect) -> Bool {
        width > 0 && height > 0 && other.width > 0 && other.height > 0
            && minX < other.maxX && maxX > other.minX
            && minY < other.maxY && maxY > other.minY
    }
}

/// Platform-neutral rules for rounding saved window frames and clamping restored frames to visible screens.
public enum WindowFrameRules {
    public static let minimumRestorableSide = 200.0

    public static func rounded(_ rect: WindowRect) -> [Double] {
        [rect.x, rect.y, rect.width, rect.height].map { ($0 * 2).rounded() / 2 }
    }

    public static func restored(_ values: [Double], visibleScreens: [WindowRect]) -> WindowRect? {
        guard values.count == 4 else { return nil }
        var frame = WindowRect(x: values[0], y: values[1], width: values[2], height: values[3])
        guard frame.width >= minimumRestorableSide,
              frame.height >= minimumRestorableSide,
              let visible = visibleScreens.first(where: { $0.intersects(frame) }) else { return nil }
        frame.width = min(frame.width, visible.width)
        frame.height = min(frame.height, visible.height)
        frame.x = min(max(frame.minX, visible.minX), visible.maxX - frame.width)
        frame.y = min(max(frame.minY, visible.minY), visible.maxY - frame.height)
        return frame
    }
}
