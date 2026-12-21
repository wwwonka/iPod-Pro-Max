#if os(macOS)
import AppKit
import Testing
@testable import AppUI

@MainActor
@Suite struct ArtworkFitTests {
    @Test func lcdAndReusedArtistPanelShowWholeThumbnails() throws {
        let slot = NSRect(x: 0, y: 0, width: 160, height: 160)
        let lcd = LCDArtworkButton(frame: slot)
        let panel = AlbumArtworkPanel(frame: slot)
        panel.layoutSubtreeIfNeeded()
        for (width, height, expected) in [
            (16, 9, NSRect(x: 0, y: 35, width: 160, height: 90)),
            (9, 16, NSRect(x: 35, y: 0, width: 90, height: 160)),
            (16, 16, slot)
        ] {
            let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { rect in
                NSColor.red.setFill()
                rect.fill()
                return true
            }
            panel.setCoverImage(image, isPlaceholder: false)
            let cover = try #require(panel.subviews.first?.subviews.first?.layer?.sublayers?.first)
            #expect(cover.contents != nil)
            #expect(cover.contentsGravity == .resizeAspect)
            #expect(cover.frame == expected)

            lcd.showArtwork(image, key: "\(width)x\(height)")
            let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 160, pixelsHigh: 160,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            let context = try #require(NSGraphicsContext(bitmapImageRep: bitmap))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            context.cgContext.clear(slot)
            lcd.draw(slot)
            NSGraphicsContext.restoreGraphicsState()
            for x in [1, 34, 36, 80, 124, 126, 158] {
                for y in [1, 34, 36, 80, 124, 126, 158] {
                    let pixel = try #require(bitmap.colorAt(x: x, y: y))
                    #expect((pixel.alphaComponent > 0.9) == expected.contains(NSPoint(x: x, y: y)))
                }
            }
        }
    }
}
#endif
