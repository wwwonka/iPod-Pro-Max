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

/// How a grid of covers fills this width. The covers keep the size the user chose: what is left goes
/// between the columns.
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
        rowGap = isAlbums ? AlbumArtworkStyle.gridGap : 20
        let room = max(0, width - margin * 2)
        columns = max(1, Int((room + rowGap) / (max(1, artworkSize) + rowGap)))
        tileWidth = isAlbums && room > 0 ? min(max(1, floor(room)), artworkSize) : artworkSize
        tileHeight = (tileWidth * tall).rounded() + (isAlbums ? AlbumArtworkStyle.gridCaption : 50)
        columnGap = room > 0 && columns > 1 ? max(rowGap, (room - Double(columns) * tileWidth) / Double(columns - 1)) : rowGap
    }
}
