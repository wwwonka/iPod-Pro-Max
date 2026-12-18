import CoreGraphics
import Foundation

/// Frames shared by an album tile's drawing and hit regions.
public struct AlbumTileLayout {
    public let shadow: CGRect
    public let selection: CGRect
    public let play: CGRect
    public let title: CGRect
    public let artist: CGRect

    public init(size: CGSize, compact: Bool) {
        let caption = compact ? AlbumArtworkStyle.gridCaption : AlbumArtworkStyle.looseGridCaption
        let slot = CGRect(x: 0, y: caption, width: size.width, height: max(0, size.height - caption))
        shadow = compact ? slot : slot.insetBy(dx: 3, dy: 3)
        selection = compact ? slot.insetBy(dx: -3, dy: -3) : slot
        let side = min(32, max(24, round(shadow.width * 0.165)))
        play = CGRect(x: shadow.minX + 7, y: shadow.minY + 7, width: side, height: side)
        title = CGRect(x: 0, y: compact ? 18 : 25, width: size.width, height: compact ? 18 : 19)
        artist = CGRect(x: 0, y: compact ? 1 : 6, width: size.width, height: compact ? 16 : 17)
    }
}
