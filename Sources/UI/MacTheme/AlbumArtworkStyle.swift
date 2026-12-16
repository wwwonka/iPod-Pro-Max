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
}

/// How a grid of covers fills this width. Albums keep the requested cover size (clamped only on
/// very narrow windows) and distribute leftover horizontal space equally between symmetric outer
/// margins and inter-column gutters; other grids (games) keep fixed outer margins and expand gutters.
public struct AlbumGridLayout: Equatable {
    public var columns: Int
    public var tileWidth: Double
    public var tileHeight: Double
    public var columnGap: Double
    public var rowGap: Double
    public var margin: Double

    /// `tall` is the cover's height over its width. The grids that open something else than an album
    /// (games) are a little looser.
    public init(width: Double, artworkSize: Double, tall: Double = 1, isAlbums: Bool = true) {
        let minMargin = AlbumArtworkStyle.gridMargin
        let gap = isAlbums ? AlbumArtworkStyle.gridGap : 20.0
        rowGap = gap
        let room = max(0, width - minMargin * 2)
        columns = max(1, Int((room + gap) / (max(1, artworkSize) + gap)))
        if isAlbums {
            tileWidth = min(artworkSize, max(1, room))
            let remainder = max(0, room - Double(columns) * tileWidth - Double(columns - 1) * gap)
            let extra = remainder / Double(columns + 1)
            margin = minMargin + extra
            columnGap = columns > 1 ? gap + extra : 0
        } else {
            margin = minMargin
            tileWidth = artworkSize
            columnGap = room > 0 && columns > 1 ? max(gap, (room - Double(columns) * tileWidth) / Double(columns - 1)) : gap
        }
        tileHeight = (tileWidth * tall).rounded() + (isAlbums ? AlbumArtworkStyle.gridCaption : 50)
    }
}
