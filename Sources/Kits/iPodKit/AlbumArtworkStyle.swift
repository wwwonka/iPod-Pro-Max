import Foundation

/// One surface throughout the grid, the flight and the detail page.
public enum AlbumArtworkStyle {
    public static let defaultGridSize = 160.0
    public static let gridCaption = 42.0
    public static let gridGap = 18.0
    public static let gridMargin = 24.0
    public static func cornerRadius(width: Double) -> Double { max(0, width) * (10.0 / 270.0) }
    public static let gridShadowOpacity: Float = 0.65
    public static let detailShadowOpacity: Float = 0.72
    public static let gridShadowRadius = 12.0
    public static let detailShadowRadius = 30.0
    public static let gridShadowOffset = -8.0
    public static let detailShadowOffset = -18.0

    public static func columns(width: Double, requestedSize: Double) -> Int {
        max(1, Int((max(0, width - gridMargin * 2) + gridGap) / (max(1, requestedSize) + gridGap)))
    }
    /// Fill each row with covers instead of allowing the flow layout to stretch its gutters.
    public static func fittedGridSize(width: Double, requestedSize: Double) -> Double {
        let count = columns(width: width, requestedSize: requestedSize)
        return max(1, floor((width - gridMargin * 2 - Double(count - 1) * gridGap) / Double(count)))
    }
}
