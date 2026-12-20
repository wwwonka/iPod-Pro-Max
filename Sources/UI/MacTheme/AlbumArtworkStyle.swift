import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// One surface throughout the grid, the flight and the detail page.
public enum AlbumArtworkStyle {
    public static let defaultGridSize = 160.0
    public static let gridCaption = 42.0
    /// Tiles that are not albums (games) leave more room under the cover.
    public static let looseGridCaption = 50.0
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

/// How a grid of covers fills this width, the same for every grid: covers keep the requested size
/// (clamped only on very narrow windows) and leftover horizontal space is shared equally between the
/// symmetric outer margins and the inter-column gutters.
public struct AlbumGridLayout: Equatable {
    public var columns: Int
    public var tileWidth: Double
    public var tileHeight: Double
    public var columnGap: Double
    public var rowGap: Double
    public var margin: Double

    /// `tall` is the cover's height over its width; `caption` the room for the lines under it.
    public init(width: Double, artworkSize: Double, tall: Double = 1,
                caption: Double = AlbumArtworkStyle.gridCaption) {
        let minMargin = AlbumArtworkStyle.gridMargin
        let gap = AlbumArtworkStyle.gridGap
        rowGap = gap
        let room = max(0, width - minMargin * 2)
        columns = max(1, Int((room + gap) / (max(1, artworkSize) + gap)))
        tileWidth = min(artworkSize, max(1, room))
        let remainder = max(0, room - Double(columns) * tileWidth - Double(columns - 1) * gap)
        let extra = remainder / Double(columns + 1)
        margin = minMargin + extra
        columnGap = columns > 1 ? gap + extra : 0
        tileHeight = (tileWidth * tall).rounded() + caption
    }
}

/// Where each cover sits, counted from the top left of the grid, whatever the OS that draws it.
public extension AlbumGridLayout {
    private var rowHeight: Double { tileHeight + rowGap }

    func frame(of item: Int) -> CGRect {
        CGRect(x: margin + Double(item % columns) * (tileWidth + columnGap),
               y: AlbumArtworkStyle.gridMargin + Double(item / columns) * rowHeight,
               width: tileWidth, height: tileHeight)
    }
}
