import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Visual constants for the player LCD display and hover tooltip.
public enum PlayerLCDStyle {
    public static let contentFade = 0.16
    public static let timeFade = 0.18
    public static let hoverIn = 0.13
    public static let hoverOut = 0.16
    public static let inactiveMetadata: CGFloat = 0.45
    public static let inactiveClock: CGFloat = 0.3
    public static let subtitleSize: CGFloat = 10
    public static let buttonSize: CGFloat = 10
    public static let chevronSize: CGFloat = 8
    public static let clockSize: CGFloat = 9
    public static let indicatorSize: CGFloat = 7
    public static let hoverSize: CGFloat = 10
    public static let hoverRadius: CGFloat = 3
    public static let timelineHeight: CGFloat = 7
    public static let tooltipMaxWidth: CGFloat = 220
    public static let tooltipMinWidth: CGFloat = 44
    public static let tooltipPadding: CGFloat = 14
    public static let tooltipGap: CGFloat = 3
    public static let tooltipHeight: CGFloat = 15
    public static let artworkPixels: Int = 128
}
