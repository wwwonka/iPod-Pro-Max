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

/// How a grid of covers fills this width. Albums keep fixed gutters and symmetric outer margins by
/// expanding covers to absorb the remaining width; other grids (games) keep fixed cover size and
/// expand the gutters.
public struct AlbumGridLayout: Equatable {
    public var columns: Int
    public var tileWidth: Double
    public var tileHeight: Double
    public var columnGap: Double
    public var rowGap: Double

    /// `tall` is the cover's height over its width. The grids that open something else than an album
    /// (games) are a little looser.
    public init(width: Double, artworkSize: Double, tall: Double = 1, isAlbums: Bool = true) {
        let margin = AlbumArtworkStyle.gridMargin
        let gap = isAlbums ? AlbumArtworkStyle.gridGap : 20.0
        rowGap = gap
        let room = max(0, width - margin * 2)
        columns = max(1, Int((room + gap) / (max(1, artworkSize) + gap)))
        if isAlbums, room > 0 {
            let usable = room - Double(columns - 1) * gap
            tileWidth = columns > 1 ? max(1, usable / Double(columns)) : max(1, room)
        } else {
            tileWidth = artworkSize
        }
        tileHeight = (tileWidth * tall).rounded() + (isAlbums ? AlbumArtworkStyle.gridCaption : 50)
        if isAlbums {
            columnGap = columns > 1 ? gap : 0
        } else {
            columnGap = room > 0 && columns > 1 ? max(gap, (room - Double(columns) * tileWidth) / Double(columns - 1)) : gap
        }
    }
}
