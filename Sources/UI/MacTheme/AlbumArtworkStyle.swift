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
    /// The share of leftover space added to each margin and gutter.
    public var spread: Double

    /// `tall` is the cover's height over its width; `caption` the room for the lines under it.
    /// `maxSpread` holds the covers together while the width is being dragged: the share of leftover space
    /// shrinks up to each change of column count and starts over after it, so following it would send every
    /// cover back and forth. What it leaves stays on the right until the drag ends.
    public init(width: Double, artworkSize: Double, tall: Double = 1,
                caption: Double = AlbumArtworkStyle.gridCaption, maxSpread: Double = .infinity) {
        let minMargin = AlbumArtworkStyle.gridMargin
        let gap = AlbumArtworkStyle.gridGap
        rowGap = gap
        let room = max(0, width - minMargin * 2)
        columns = max(1, Int((room + gap) / (max(1, artworkSize) + gap)))
        tileWidth = min(artworkSize, max(1, room))
        let remainder = max(0, room - Double(columns) * tileWidth - Double(columns - 1) * gap)
        spread = min(remainder / Double(columns + 1), maxSpread)
        margin = minMargin + spread
        columnGap = columns > 1 ? gap + spread : 0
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

    /// The items of every row that shows between two heights.
    func items(from top: Double, to bottom: Double, count: Int) -> Range<Int> {
        guard count > 0, bottom > top else { return 0..<0 }
        let origin = AlbumArtworkStyle.gridMargin
        let first = max(0, Int(((top - origin + rowGap) / rowHeight).rounded(.down)))
        let end = max(first, Int(((bottom - origin) / rowHeight).rounded(.up)))
        return min(count, first * columns)..<min(count, end * columns)
    }

    /// The visible items and those to decode ahead of scrolling: a screen and a half each way, but
    /// never more covers than `room`, or decoding the last ones would evict the first.
    func decoded(around visible: Range<Int>, count: Int, room: Int) -> Range<Int> {
        let rows = (visible.count + columns - 1) / columns
        let ahead = min(rows + rows / 2, max(1, (room - visible.count) / (2 * columns))) * columns
        return max(0, visible.lowerBound - ahead)..<min(count, visible.upperBound + ahead)
    }
}
