import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Grid gestures, tile appearance, and finite transitions; the grid layout itself is in AlbumArtworkStyle.
public enum AlbumGridStyle {
    public static let initialSpacing: CGFloat = AlbumArtworkStyle.gridGap
    /// The bar's button sits this far from the top and the right of the panel.
    public static let headerTrailingInset: CGFloat = 4
    public static let headerControlRadius: CGFloat = 5
    /// A changed column count during a pinch: covers glide to their new place.
    public static let pinchReflow = 0.2

    #if canImport(CoreGraphics)
    /// A highlight whose top right corner follows the panel's: same centre, so the gap stays even.
    /// `rect` has its origin at the top left (y grows downward).
    public static func headerHighlight(in rect: CGRect, panelRadius: CGFloat) -> CGPath {
        let small = headerControlRadius, large = max(small, panelRadius - headerTrailingInset)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.minX + small, y: rect.minY))
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: large)
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY), radius: small)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.minY), radius: small)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY), radius: small)
        path.closeSubpath()
        return path
    }
    #endif
    public static let thumbnailPixels = 344
    public static let pinchSpeed = 1.35
    public static let windowReflow = 0.24
    public static let reflowCurve = ViewTransitionTiming.curve
    public static let dragThreshold: CGFloat = 5
    public static let marqueeThreshold: CGFloat = 4
    public static let marqueeFill: CGFloat = 0.12
    public static let marqueeBorder: CGFloat = 0.35
    public static let tileFade = 0.14
    public static let scrollRise: CGFloat = 16
    public static let scrollDuration = 0.42
    public static let dimRing: CGFloat = 0.24
    public static let draggedCover: CGFloat = 0.35
    public static let ringWidth: CGFloat = 3
    public static let titleFontSize: CGFloat = 13
    public static let artistFontSize: CGFloat = 12
    public static let playHitInset: CGFloat = 4
    public static let gameCornerRadius: CGFloat = 3
    public static let gameRingRadius: CGFloat = 6
    public static let gameShadowOpacity: Float = 0.28
    public static let gameShadowRadius: CGFloat = 4
    public static let gameShadowOffset: CGFloat = -2
    public static let gameTilePlaceholderSize = 55.0
    public static let gameDragPlaceholderSize = 45.0
    public static let pageOpenDuration = 0.4
    public static let tileLabelFade = 0.2
    public static let coverDelay = 0.06
    public static let coverDuration = 0.38
    public static let coverRise: CGFloat = 8
    public static let headingRise: CGFloat = 3
    public static let headingDelay = 0.24
    public static let controlDuration = 0.26
    public static let arrivalRise: CGFloat = 4
}

/// Finder-style drag stack and its song-count badge.
public enum AlbumDragStyle {
    public static let scale = 0.82
    public static let radius: CGFloat = 4
    public static let singleOpacity: CGFloat = 0.78
    public static let stackOpacity: CGFloat = 0.85
    public static let borderOpacity: CGFloat = 0.35
    public static let stackScale = 0.74
    public static let offsetScale: CGFloat = 0.7
    public static let verticalOffset: CGFloat = -4
    public static let offsets: [(CGFloat, CGFloat, CGFloat)] = [(-6, 10, -4), (6, 4, 4), (0, 0, 0)]
    public static let badgeFont: CGFloat = 12
    public static let badgeHeight: CGFloat = 22
    public static let badgePadding: CGFloat = 12
    public static let badgeInset: CGFloat = 2
}
