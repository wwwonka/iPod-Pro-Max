import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Where the parts of a section's controls sit, open or closed, and how they travel between the two.
///
/// `x` is measured from the controls' trailing edge, which never moves and is the toolbar search's:
/// positions compare between the two states. There is one loupe glyph for both states.
/// It travels with the field's prompt beside it, and the field is uncovered, or covered again, from
/// the trailing edge to the loupe, over the same time and curve.
public struct SectionControlsLayout: Equatable, Sendable {
    /// The closed state's button: what is clicked and highlighted.
    public let loupe: CGRect
    public let field: CGRect
    public let glyph: CGRect
    public let menu: CGRect
    /// The controls' width without the counter, open or closed: were it to change, their frame would have to
    /// move in the very same frame as the parts inside it.
    public static var width: CGFloat { -SectionControlsLayout(open: true).menu.minX }

    public init(open: Bool) {
        typealias S = SectionControlsStyle
        loupe = CGRect(x: -S.loupeWidth, y: 0, width: S.loupeWidth, height: S.height)
        // Around the loupe's centre line.
        field = CGRect(x: -S.fieldWidth, y: (S.height - S.fieldHeight) / 2, width: S.fieldWidth, height: S.fieldHeight)
        glyph = CGRect(x: open ? field.minX + S.fieldGlyphX : loupe.minX, y: S.glyphOffset, width: S.loupeWidth, height: S.height)
        menu = CGRect(x: (open ? field : loupe).minX - S.gap - S.menuWidth, y: 0, width: S.menuWidth, height: S.height)
    }

    /// The offset a part starts from so that it leaves from where it is seen, and ends at zero, in place.
    public static func offset(seenAt x: CGFloat, restingAt target: CGFloat) -> CGFloat { x - target }

    /// How much of the field is still covered, from its leading edge, with the glyph seen at `x`.
    public static func covered(glyphSeenAt x: CGFloat) -> CGFloat {
        max(0, x - SectionControlsLayout(open: true).glyph.minX)
    }
}
