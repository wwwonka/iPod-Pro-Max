import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// A section's `[counter] [☰ ⌄] [🔍 Filter]`: sizes, corners and motion.
public enum SectionControlsStyle {
    /// From the top and the right of the panel; with `height`, the 28 pt of the bar.
    public static let inset: CGFloat = 5
    public static let height: CGFloat = 18
    /// Every corner but the one that follows the panel's.
    public static let radius: CGFloat = 3

    public static let menuWidth: CGFloat = 32
    /// Frames of the two symbols in the menu button, so their ink has the same margins and centre line.
    public static let menuIcon = CGRect(x: 2.5, y: 0, width: 17, height: 18)
    public static let menuChevron = CGRect(x: 19.75, y: 0.5, width: 9, height: 18)
    public static let menuSymbolSize = 13.0
    public static let chevronSymbolSize = 8.0

    public static let gap: CGFloat = 2
    public static let loupeWidth: CGFloat = 22
    public static let fieldWidth: CGFloat = 150
    public static let fieldSymbolSize = 11.0
    /// The loupe and the clear button inside the open field.
    public static let fieldIconWidth: CGFloat = 20
    public static let fieldFontSize: CGFloat = 12
    public static let fieldBorder: CGFloat = 1
    public static let fieldFill: CGFloat = 0.10
    public static let hoverFill: CGFloat = 0.09
    public static let pressFill: CGFloat = 0.16

    public static let counterFontSize: CGFloat = 12
    /// Between the counter and the menu button: the gradient the counter comes out of.
    public static let counterGap: CGFloat = 8
    public static let counterEntrance = 0.25
    /// The counter only fades as it leaves, like the sidebar's page dots.
    public static let counterFade = SidebarSwipeStyle.dotsConcealDuration

    public struct Corners: Equatable, Sendable {
        public var topLeft, topRight, bottomRight, bottomLeft: CGFloat

        /// The corners as they can be drawn in `size`: the two arcs of a side never overlap. The top
        /// right one, the only large one, gives way: `topRight + bottomRight <= height` and
        /// `topRight + topLeft <= width`.
        public func fitted(width: CGFloat, height: CGFloat) -> Corners {
            var result = self
            result.topRight = max(0, min(topRight, height - bottomRight, width - topLeft))
            return result
        }
    }

    /// The control that really is in the panel's top right corner follows it, around the same centre,
    /// as far as its height allows: a 23 pt panel asks for 18, which leaves no room for the corner below.
    public static func corners(inTopRightPanelCorner: Bool, panelRadius: CGFloat) -> Corners {
        let large = inTopRightPanelCorner ? max(radius, panelRadius - inset) : radius
        return Corners(topLeft: radius, topRight: large, bottomRight: radius, bottomLeft: radius)
            .fitted(width: loupeWidth, height: height)
    }

    #if canImport(CoreGraphics)
    /// `rect` has its origin at the top left (y grows downward).
    public static func path(in rect: CGRect, corners: Corners) -> CGPath {
        let corners = corners.fitted(width: rect.width, height: rect.height)
        let path = CGMutablePath()
        let topLeft = CGPoint(x: rect.minX, y: rect.minY), topRight = CGPoint(x: rect.maxX, y: rect.minY)
        let bottomRight = CGPoint(x: rect.maxX, y: rect.maxY), bottomLeft = CGPoint(x: rect.minX, y: rect.maxY)
        path.move(to: CGPoint(x: rect.minX + corners.topLeft, y: rect.minY))
        path.addArc(tangent1End: topRight, tangent2End: bottomRight, radius: corners.topRight)
        path.addArc(tangent1End: bottomRight, tangent2End: bottomLeft, radius: corners.bottomRight)
        path.addArc(tangent1End: bottomLeft, tangent2End: topLeft, radius: corners.bottomLeft)
        path.addArc(tangent1End: topLeft, tangent2End: topRight, radius: corners.topLeft)
        path.closeSubpath()
        return path
    }
    #endif
}
