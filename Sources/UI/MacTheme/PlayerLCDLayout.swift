import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// The LCD geometry, kept independent of AppKit and measured text rendering.
public struct PlayerLCDLayout {
    public var cover: CGRect
    public var previousMode: CGRect
    public var nextMode: CGRect
    public var title: CGRect
    public var subtitle: CGRect
    public var elapsed: CGRect
    public var remaining: CGRect
    public var more: CGRect
    public var stopSync: CGRect
    public var cancel: CGRect
    public var indicator: CGRect
    public var plot: CGRect
    public var progressOverlay: CGRect
    public var spinner: CGRect

    public init(width: CGFloat, height: CGFloat, hasCover: Bool, naturalTitleWidth: CGFloat,
                baseline: CGFloat, xHeight: CGFloat, canStop: Bool, rate: Double,
                idle: Bool, expanded: Bool, hasActivity: Bool) {
        cover = CGRect(origin: CGPoint(x: 0, y: 0), size: CGSize(width: height, height: height))
        let artEdge: CGFloat = hasCover ? height : 0
        previousMode = CGRect(origin: CGPoint(x: width - 16, y: height - 18), size: CGSize(width: 16, height: 16))
        nextMode = CGRect(origin: CGPoint(x: width - 16, y: 4), size: CGSize(width: 16, height: 16))
        let left = artEdge + 6, right: CGFloat = 19
        let availableWidth = max(0, width - left - right)
        // A little room past the measured text, and whole-point positions: the last glyph is never clipped.
        let titleWidth = min(max(0, availableWidth - 40), ceil(naturalTitleWidth) + 4)
        // The stop button sits right of the title: center the pair, not the title alone.
        let stopWidth: CGFloat = canStop ? 14 : 0
        let start = (left + (availableWidth - titleWidth - stopWidth) / 2).rounded()
        title = CGRect(origin: CGPoint(x: start, y: height - 19.5), size: CGSize(width: titleWidth, height: 15))
        // Long secondary metadata shares the lower row with the clocks: keep
        // its scrolling viewport between them so glyphs can never overlap.
        let clockClearance: CGFloat = rate == 1 ? 60 : 90
        subtitle = CGRect(origin: CGPoint(x: left + clockClearance, y: height - 31.5),
                          size: CGSize(width: max(0, availableWidth - clockClearance - 60), height: 12))
        if idle { title.origin.y = 14 }
        elapsed = CGRect(origin: CGPoint(x: left, y: 4), size: CGSize(width: rate == 1 ? 54 : 84, height: 12))
        remaining = CGRect(origin: CGPoint(x: width - right - 54, y: 3), size: CGSize(width: 54, height: 14))
        // The dots sit at the middle of the title's lowercase letters, on the same line.
        let dotsY = title.origin.y + baseline + xHeight / 2
        more = CGRect(origin: CGPoint(x: title.origin.x + title.size.width, y: (dotsY * 2).rounded() / 2 - 8), size: CGSize(width: 18, height: 16))
        // The ⓧ hangs on the end of the title, centred on its lowercase letters like the dots.
        stopSync = CGRect(origin: CGPoint(x: title.origin.x + title.size.width, y: (dotsY * 2).rounded() / 2 - 7), size: CGSize(width: 14, height: 14))
        cancel = CGRect(origin: CGPoint(x: width - 52, y: 3), size: CGSize(width: 16, height: 16))
        indicator = CGRect(origin: CGPoint(x: width - 72, y: 7), size: CGSize(width: 26, height: 9))
        plot = CGRect(origin: CGPoint(x: artEdge, y: 0), size: CGSize(width: max(0, width - artEdge), height: expanded && !hasActivity ? height - 3 : 7))
        progressOverlay = CGRect(origin: CGPoint(x: artEdge, y: 0), size: CGSize(width: max(0, width - artEdge), height: 7))
        spinner = CGRect(origin: CGPoint(x: width - 72, y: 3), size: CGSize(width: 12, height: 12))
    }

    public static func tooltip(handle: CGRect, textWidth: CGFloat) -> CGRect {
        let width = min(PlayerLCDStyle.tooltipMaxWidth,
                        max(PlayerLCDStyle.tooltipMinWidth, ceil(textWidth) + PlayerLCDStyle.tooltipPadding))
        let midX = handle.origin.x + handle.size.width / 2
        let maxY = handle.origin.y + handle.size.height
        return CGRect(origin: CGPoint(x: midX - width / 2, y: maxY + PlayerLCDStyle.tooltipGap),
                      size: CGSize(width: width, height: PlayerLCDStyle.tooltipHeight))
    }
}
