import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Where the parts of a section's controls sit, open or closed, and how they travel between the two.
///
/// `x` is measured from the controls' trailing edge, which never moves: positions compare between the
/// two states. One distance drives the movement: the field's leading edge and the loupe, the same one
/// open and closed, are always equally far from where they rest. The closed field is the loupe's
/// highlight, so the one grows out of the other, and the text keeps its distance to the loupe.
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
        field = CGRect(x: -S.fieldWidth, y: 0, width: S.fieldWidth, height: S.height)
        glyph = CGRect(x: (open ? field : loupe).minX, y: S.glyphOffset, width: S.loupeWidth, height: S.height)
        menu = CGRect(x: (open ? field : loupe).minX - S.gap - S.menuWidth, y: 0, width: S.menuWidth, height: S.height)
    }

    /// The offset a part starts from so that it leaves from where it is seen, and ends at zero, in place.
    public static func offset(seenAt x: CGFloat, restingAt target: CGFloat) -> CGFloat { x - target }

    /// How far the field's leading edge is from its resting place, with the glyph seen at `x`.
    public static func travel(glyphSeenAt x: CGFloat) -> CGFloat {
        offset(seenAt: x, restingAt: SectionControlsLayout(open: true).glyph.minX)
    }
}
