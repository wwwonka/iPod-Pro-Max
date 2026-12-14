#if canImport(AppKitBackend)
import AppKit
import AppLogic

/// Draws the drag image from covers already held by the grid; never reads or decodes files.
@MainActor enum AlbumDragPreview {
    static func image(for draggedAlbums: [AlbumInfo], artworkSize: Double, artwork: @escaping (AlbumInfo, Bool) -> NSImage) -> NSImage {
        let side = round(artworkSize * 0.82)
        if draggedAlbums.count <= 1 {
            let source = draggedAlbums.first.map { artwork($0, true) } ?? NSImage()
            return NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
                NSGraphicsContext.current?.imageInterpolation = .high
                let path = NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4)
                path.addClip()
                source.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 0.78)
                return true
            }
        }
        // Several albums: a stack of smaller covers in the space of one, with the song count
        // in a red badge at its lower right, like Finder's.
        let stackAlbums = Array(draggedAlbums.prefix(3))
        let canvasSize = NSSize(width: side, height: side)
        let trackCount = draggedAlbums.reduce(0) { $0 + $1.rows.count }
        let mini = round(side * 0.74 / 3)
        return NSImage(size: canvasSize, flipped: false) { _ in
            NSGraphicsContext.current?.imageInterpolation = .high
            let offsets: [(CGFloat, CGFloat, CGFloat)] = [(-6, 10, -4), (6, 4, 4), (0, 0, 0)]
            let start = max(0, offsets.count - stackAlbums.count)
            for (idx, album) in stackAlbums.enumerated().reversed() {
                let (dx0, dy0, angle) = offsets[start + idx]
                let dx = dx0 * 0.7, dy = dy0 * 0.7 - 4
                let img = artwork(album, idx == 0)
                NSGraphicsContext.saveGraphicsState()
                let center = NSPoint(x: canvasSize.width / 2 + dx, y: canvasSize.height / 2 + dy)
                let xform = NSAffineTransform()
                xform.translateX(by: center.x, yBy: center.y)
                xform.rotate(byDegrees: angle)
                xform.translateX(by: -mini / 2, yBy: -mini / 2)
                xform.concat()
                let rect = NSRect(x: 0, y: 0, width: mini, height: mini)
                NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).addClip()
                img.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 0.85)
                NSColor.white.withAlphaComponent(0.35).setStroke()
                let border = NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4)
                border.lineWidth = 1
                border.stroke()
                NSGraphicsContext.restoreGraphicsState()
            }
            let badgeText = "\(trackCount)" as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12, weight: .bold),
                .foregroundColor: NSColor.white
            ]
            let textSize = badgeText.size(withAttributes: attrs)
            let badgeW = max(22, textSize.width + 12)
            let badgeRect = NSRect(x: canvasSize.width - badgeW - 2, y: 2, width: badgeW, height: 22)
            NSColor.systemRed.setFill()
            NSBezierPath(roundedRect: badgeRect, xRadius: 11, yRadius: 11).fill()
            badgeText.draw(at: NSPoint(x: badgeRect.midX - textSize.width / 2, y: badgeRect.midY - textSize.height / 2), withAttributes: attrs)
            return true
        }
    }
}
#endif
