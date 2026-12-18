import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Where the parts of a section's controls sit, open or closed, and how they travel between the two.
///
/// `x` is measured from the controls' trailing edge, which never moves: positions stay comparable
/// while the controls change width. There is one loupe glyph for both states. It travels, and the
/// field is uncovered or covered again by the same distance, over the same time and curve.
public struct SectionControlsLayout: Equatable, Sendable {
    /// The closed state's button: what is clicked and highlighted.
    public let loupe: CGRect
    public let field: CGRect
    public let glyph: CGRect
    public let menu: CGRect

    public init(open: Bool) {
        typealias S = SectionControlsStyle
        loupe = CGRect(x: -S.loupeWidth, y: 0, width: S.loupeWidth, height: S.height)
        field = CGRect(x: -S.fieldWidth, y: 0, width: S.fieldWidth, height: S.height)
        glyph = open ? CGRect(x: field.minX + S.fieldGlyphX, y: 0, width: S.loupeWidth, height: S.height) : loupe
        menu = CGRect(x: (open ? field : loupe).minX - S.gap - S.menuWidth, y: 0, width: S.menuWidth, height: S.height)
    }

    /// The offset a part starts from so that it leaves from where it is seen, and ends at zero, in place.
    public static func offset(seenAt x: CGFloat, restingAt target: CGFloat) -> CGFloat { x - target }

    /// How far the field is still covered, past the resting glyph's trailing edge, with the glyph seen at `x`.
    public static func covered(glyphSeenAt x: CGFloat) -> CGFloat {
        max(0, x - SectionControlsLayout(open: true).glyph.minX)
    }
}
