import CoreGraphics
import Foundation

/// The compact header that takes over once a collection page's own buttons have scrolled away:
/// its geometry, and when it shows.
public enum CompactHeaderStyle {
    public static let height: CGFloat = 56
    /// The title starts, the buttons end and the hairline is inset on the page's margins.
    public static let margin: CGFloat = AlbumPageStyle.margin
    public static let titleSize: CGFloat = 17
    public static let subtitleSize: CGFloat = 11
    public static let titleHeight: CGFloat = 22
    public static let subtitleHeight: CGFloat = 14
    public static let textToButtonsGap: CGFloat = 16
    public static let ruleHeight: CGFloat = 0.5
    public static let ruleOpacity: CGFloat = 0.08
    /// How far back past the threshold the page must scroll before the header leaves.
    public static let hysteresis: CGFloat = 8

    /// The scroll offset (0 at the top of the page) from which the header shows: the header's
    /// buttons are gone. With pinned columns, it shows as soon as they reach its bottom edge, so
    /// they don't jump.
    public static func threshold(buttonsBottom: CGFloat, columnsTop: CGFloat?) -> CGFloat {
        guard let columnsTop else { return buttonsBottom }
        return min(buttonsBottom, columnsTop - height)
    }

    /// A page that can't scroll as far as the threshold never shows it, bouncing included.
    public static func isVisible(offset: CGFloat, threshold: CGFloat, maxOffset: CGFloat, wasVisible: Bool) -> Bool {
        guard threshold > 0, maxOffset >= threshold else { return false }
        return offset >= (wasVisible ? threshold - hysteresis : threshold)
    }

    /// The offset that keeps a revealed row (its top, from the page's top) below a header
    /// covering `covered` points, or nil when it already is.
    public static func offsetRevealing(rowTop: CGFloat, offset: CGFloat, covered: CGFloat) -> CGFloat? {
        rowTop - offset < covered ? max(0, rowTop - covered) : nil
    }

    /// The round buttons, right to left from the trailing margin.
    public static func buttonFrames(width: CGFloat, count: Int) -> [CGRect] {
        let side = AlbumPageStyle.circleSize
        return (0..<max(0, count)).map { index in
            CGRect(x: width - margin - side - CGFloat(index) * (side + AlbumPageStyle.buttonGap),
                   y: (height - side) / 2, width: side, height: side)
        }
    }

    public static func controlsFrame(width: CGFloat, buttonCount: Int, preferred: CGFloat) -> CGRect {
        let buttons = buttonFrames(width: width, count: buttonCount)
        let right = buttons.last.map { $0.minX - textToButtonsGap } ?? width - margin
        let size = min(preferred, max(0, right - margin))
        return CGRect(x: right - size, y: (height - SectionControlsStyle.height) / 2,
                      width: size, height: SectionControlsStyle.height)
    }

    /// Title over subtitle, from the leading margin to the buttons.
    public static func textFrames(width: CGFloat, buttonCount: Int, controlsWidth: CGFloat = 0) -> (title: CGRect, subtitle: CGRect) {
        let controls = controlsFrame(width: width, buttonCount: buttonCount, preferred: controlsWidth)
        let right = controls.minX - (controlsWidth > 0 ? textToButtonsGap : 0)
        let x = margin - AlbumPageStyle.textInset
        let top = ((height - titleHeight - subtitleHeight) / 2).rounded()
        let textWidth = max(0, right - x)
        return (CGRect(x: x, y: top, width: textWidth, height: titleHeight),
                CGRect(x: x, y: top + titleHeight, width: textWidth, height: subtitleHeight))
    }
}
