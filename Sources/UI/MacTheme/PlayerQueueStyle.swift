import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Visual constants and frame geometry for the Up Next queue popover and its rows.
public enum PlayerQueueStyle {
    public static let coverPixels = 80
    public static let coverRadius: CGFloat = 4
    public static let titleSize: CGFloat = 12
    public static let detailSize: CGFloat = 10
    public static let rowHeight: CGFloat = 46
    public static let size = CGSize(width: 390, height: 420)
    public static let controlSize: CGFloat = 14
    public static let shuffleX: CGFloat = 12
    public static let repeatX: CGFloat = 48
    public static let scrollFrame = CGRect(origin: CGPoint(x: 0, y: 0), size: CGSize(width: 390, height: 374))
    public static let emptyFrame = CGRect(origin: CGPoint(x: 20, y: 200), size: CGSize(width: 350, height: 22))
    public static let clearFrame = CGRect(origin: CGPoint(x: 310, y: 382), size: CGSize(width: 68, height: 26))
    public static let coverFrame = CGRect(origin: CGPoint(x: 10, y: 6), size: CGSize(width: 34, height: 34))
    public static func controlFrame(x: CGFloat) -> CGRect { CGRect(origin: CGPoint(x: x, y: 380), size: CGSize(width: 32, height: 30)) }
    public static func titleFrame(width: CGFloat) -> CGRect { CGRect(origin: CGPoint(x: 54, y: 24), size: CGSize(width: max(0, width - 116), height: 16)) }
    public static func artistFrame(width: CGFloat) -> CGRect { CGRect(origin: CGPoint(x: 54, y: 8), size: CGSize(width: max(0, width - 116), height: 14)) }
    public static func durationFrame(width: CGFloat) -> CGRect { CGRect(origin: CGPoint(x: width - 58, y: 16), size: CGSize(width: 48, height: 14)) }
}
