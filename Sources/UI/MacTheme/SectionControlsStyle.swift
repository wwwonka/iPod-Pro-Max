import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// A section's `[counter] [☰ ⌄] [🔍 Filter]`: sizes, corners and motion.
public enum SectionControlsStyle {
    /// From the top of the page.
    public static let inset: CGFloat = 8
    /// From a page's right edge to the window's: the 3 pt panel margin, less the point by which the
    /// split view's content is wider than the window.
    public static let pageRightGap: CGFloat = 2
    /// From the page's right edge: the loupe's highlight, and the open field, end where the toolbar's search does.
    public static let trailingInset = CGFloat(WindowChromeMetrics.searchFieldRightGap) - pageRightGap
    public static let height: CGFloat = 18
    /// Every corner but the one that follows the panel's.
    public static let radius: CGFloat = 3

    public static let menuWidth: CGFloat = 34
    /// Frames of the two symbols in the menu button, so their ink has the same margins and centre line.
    public static let menuIcon = CGRect(x: 2.5, y: 0, width: 17, height: 18)
    public static let menuChevron = CGRect(x: 22.25, y: 0, width: 9, height: 18)
    public static let menuSymbolSize = 13.0
    public static let chevronSymbolSize = 8.0

    public static let gap: CGFloat = 16
    public static let loupeWidth: CGFloat = 18
    public static let fieldWidth: CGFloat = 150
    public static let fieldSymbolSize = 11.0
    /// The loupe's 18 pt frame inside the open field.
    public static let fieldGlyphX: CGFloat = 3
    /// The symbol sits high in its frame.
    public static let glyphOffset: CGFloat = 0.5
    public static let fieldFontSize: CGFloat = 11
    /// Lines the typed text up with the loupe, and `Filter` with the typed text.
    public static let fieldTextOffset: CGFloat = 3
    public static let fieldTextX: CGFloat = 24
    public static let placeholderX: CGFloat = 23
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
    public static let fieldClose = 0.26
    /// Starts gently and settles without passing its end.
    public static let fieldCurve = (0.32, 0.72, 0.0, 1.0)
    public static let fieldFade = 0.16
    /// The field is uncovered by a soft edge, and with room around it for the focus ring.
    public static let fieldFeather: CGFloat = 16
    public static let fieldRingRoom: CGFloat = 6
    public static let fieldHeight: CGFloat = 20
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
