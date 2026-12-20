import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// A section's `[counter] [☰ ⌄] [🔍 Filter]`: sizes, corners and motion.
public enum SectionControlsStyle {
    /// The band they are centred in: a grid's bar, or the row above a list's column titles.
    public static let bandHeight: CGFloat = 28
    /// From the top of the page.
    public static let inset: CGFloat = (bandHeight - height) / 2
    /// From a page's right edge to the window's: the 3 pt panel margin, less the point by which the
    /// split view's content is wider than the window.
    public static let pageRightGap: CGFloat = 2
    /// The loupe's highlight, and the open field, end this far inside the toolbar's search.
    public static let searchInset: CGFloat = 6
    /// From the page's right edge.
    public static let trailingInset = CGFloat(WindowChromeMetrics.searchFieldRightGap) - pageRightGap + searchInset
    public static let height: CGFloat = 20
    /// Every corner but the one that follows the panel's.
    public static let radius: CGFloat = 3

    public static let menuWidth: CGFloat = 34
    /// Frames of the two symbols in the menu button, so their ink has the same margins and centre line.
    public static let menuIcon = CGRect(x: 2.5, y: 0, width: 17, height: 20)
    public static let menuChevron = CGRect(x: 22.25, y: 0, width: 9, height: 20)
    public static let menuSymbolSize = 13.0
    public static let chevronSymbolSize = 8.0

    public static let gap: CGFloat = 16
    public static let loupeWidth: CGFloat = 22
    /// The Back chevron has no plate: it sits this much closer to the leading edge than the loupe's mirror image.
    public static let backLeadingPull: CGFloat = 6
    /// The Back chevron's leading x, the loupe's mirror image pulled toward the sidebar, then halved.
    public static func backX(trailingGap: CGFloat) -> CGFloat { max(0, trailingGap - backLeadingPull) / 2 }
    /// SF Symbols' `.appear` / `.disappear`: a slight scale with a fade.
    public static let backAppearScale: CGFloat = 0.6
    public static let backAppearDuration: CGFloat = 0.22
    /// The appear curve's control points, with a slight overshoot.
    public static let backAppearCurve: (Float, Float, Float, Float) = (0.2, 0.9, 0.3, 1.1)
    public static let fieldWidth: CGFloat = 150
    public static let fieldSymbolSize = 11.0
    /// The symbol sits high in its frame.
    public static let glyphOffset: CGFloat = 0.5
    public static let fieldFontSize: CGFloat = 11
    /// Lines the typed text up with the loupe, and `Filter` with the typed text.
    public static let fieldTextOffset: CGFloat = 3
    public static let fieldTextX: CGFloat = 23
    /// `Filter` starts where its first letter does once typed.
    public static let placeholderX: CGFloat = 23
    /// The caret straddles the place of the text: in the empty field it stands back, clear of `Filter`.
    public static let emptyCaretLead: CGFloat = 1
    /// The text comes out of the trailing edge through this fade.
    public static let fieldTextFade: CGFloat = 10
    public static let fieldBorder: CGFloat = 1
    public static let hoverFill: CGFloat = 0.09
    public static let pressFill: CGFloat = 0.16

    public static let counterFontSize: CGFloat = 12
    /// Space between the counter and the menu button.
    public static let counterGap: CGFloat = 8
    public static let counterEntrance = 0.36
    public static let counterOpacity = 0.28
    public static let counterTranslation: CGFloat = 12
    public static let fieldOpen = 0.38
    public static let fieldClose = 0.46
    /// Starts gently and settles without passing its end.
    public static let fieldCurve = (0.32, 0.72, 0.0, 1.0)
    public static let fieldFade = 0.16
    /// The counter only fades as it leaves, like the sidebar's page dots.
    public static let counterFade = 0.18

    public struct Corners: Equatable, Sendable {
        public var topLeft, topRight, bottomRight, bottomLeft: CGFloat
    }

    /// The control that really is in the panel's top right corner follows it, around the same centre.
    /// A 23 pt panel asks for 18 pt, the control's whole height: `path` joins it to the corner below.
    public static func corners(inTopRightPanelCorner: Bool, panelRadius: CGFloat) -> Corners {
        let large = inTopRightPanelCorner ? max(radius, panelRadius - 5) : radius
        return Corners(topLeft: radius, topRight: large, bottomRight: radius, bottomLeft: radius)
    }

    #if canImport(CoreGraphics)
    /// `rect` has its origin at the top left (y grows downward).
    ///
    /// Each corner is an arc of its own circle, and two neighbours are joined by their common outer
    /// tangent. While both arcs fit along a side that tangent is the side itself; when they don't (18 pt
    /// and 3 pt on an 18 pt height) it slants from one to the other, so neither arc is cut short.
    public static func path(in rect: CGRect, corners: Corners) -> CGPath {
        // Wider than the rect, an arc would start outside it.
        let radii = [corners.topLeft, corners.topRight, corners.bottomRight, corners.bottomLeft]
            .map { min(max(0, $0), rect.width) }
        let centres = [CGPoint(x: rect.minX + radii[0], y: rect.minY + radii[0]),
                       CGPoint(x: rect.maxX - radii[1], y: rect.minY + radii[1]),
                       CGPoint(x: rect.maxX - radii[2], y: rect.maxY - radii[2]),
                       CGPoint(x: rect.minX + radii[3], y: rect.maxY - radii[3])]
        // Clockwise on screen: the direction each side faces, from the top one.
        let sides = [CGVector(dx: 0, dy: -1), CGVector(dx: 1, dy: 0), CGVector(dx: 0, dy: 1), CGVector(dx: -1, dy: 0)]
        let normals = (0..<4).map { i -> CGVector in
            let next = (i + 1) % 4
            return tangentNormal(from: centres[i], radius: radii[i], to: centres[next], radius: radii[next]) ?? sides[i]
        }
        let path = CGMutablePath()
        for i in 0..<4 {
            let from = normals[(i + 3) % 4], to = normals[i]
            let sweep = atan2(from.dx * to.dy - from.dy * to.dx, from.dx * to.dx + from.dy * to.dy)
            // The straight run to the arc's start comes with it.
            path.addRelativeArc(center: centres[i], radius: radii[i], startAngle: atan2(from.dy, from.dx),
                                delta: max(0, sweep))
        }
        path.closeSubpath()
        return path
    }

    /// Where the common outer tangent of two circles faces, going clockwise on screen from the first to
    /// the second; nil when they share a centre.
    private static func tangentNormal(from a: CGPoint, radius r1: CGFloat,
                                      to b: CGPoint, radius r2: CGFloat) -> CGVector? {
        let distance = hypot(b.x - a.x, b.y - a.y)
        guard distance > 0.000_001 else { return nil }
        let ux = (b.x - a.x) / distance, uy = (b.y - a.y) / distance
        let cosine = max(-1, min(1, (r1 - r2) / distance)), sine = (1 - cosine * cosine).squareRoot()
        return CGVector(dx: cosine * ux + sine * uy, dy: cosine * uy - sine * ux)
    }
    #endif
}
