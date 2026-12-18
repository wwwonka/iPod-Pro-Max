#if os(macOS)
import AppKit
import AppLogic
import MacTheme
import Testing
@testable import AppUI

@MainActor @Suite struct ArtistBrowseMacTests {
    @Test func reusedAvatarInheritsSectionSymbolForAllAndIndividualRows() throws {
        let cell = GroupList.GroupCell(id: .init("test"))
        cell.frame = NSRect(x: 0, y: 0, width: 250, height: 46)
        for page in [SidebarItem.artists, .classical, .soundtracks] {
            for all in [true, false] {
                var group = NamedGroup(id: "Björk", count: 1, isAllEntry: all)
                group.isFavoriteArtist = !all
                cell.showGroup(group, sectionIcon: page.icon, favoriteIcon: .star)
                cell.layoutSubtreeIfNeeded()
                #expect(cell.avatar.sectionIcon == page.icon)
                let glyph = try #require(cell.avatar.subviews.compactMap { $0 as? NSImageView }.first)
                #expect(glyph.image != nil && !glyph.isHidden)
                #expect(abs(glyph.frame.midX - cell.avatar.bounds.midX) <= 1)
                #expect(abs(glyph.frame.midY - cell.avatar.bounds.midY) <= 1)
                #expect(cell.badge.isHidden == all)
                if !all { #expect(cell.badge.frame.minX > cell.name.frame.maxX) }
            }
        }
    }

    @Test func individualFavoriteAndPersistentFilter() {
        let header = ArtistTitleView(frame: NSRect(x: 0, y: 0, width: 600, height: 92))
        var toggled = false
        var options = AlbumBrowserOptions.artistAlbums
        options.favoritesOnly = true
        for value: Bool? in [true, false, nil] {
            header.updateBrowse(.init(allTitle: "All Artists", options: options, counter: "No items", icon: .star,
                                      favorite: value, onToggle: { toggled.toggle() }, onChoice: { _ in }))
            header.layoutSubtreeIfNeeded()
            #expect(header.favorite.isHidden == (value == nil))
            #expect((header.favorite.fill != nil) == (value == true))
            if value != nil {
                #expect((header.favorite.knockout != nil) == (value == true))
                #expect((header.favorite.image != nil) == (value == false))
            }
            #expect(header.counter.frame.maxX < header.filter.frame.minX)
            #expect(header.counter.stringValue == "No items")
            #expect(header.filter.subviews.compactMap { $0 as? NSImageView }.allSatisfy { $0.contentTintColor == .controlAccentColor })
            if value == true { header.favorite.performClick(nil) }
        }
        #expect(toggled)
    }

    @Test(arguments: ["heart.fill", "star.fill"]) func theMarkedFavoriteIsCutOutOfItsDisc(_ name: String) throws {
        let side = ArtistLayoutMetrics.actionSide
        let button = CircleButton(symbolName: "heart", size: 12, tint: .controlAccentColor)
        button.frame = NSRect(x: 0, y: 0, width: side, height: side)
        button.fill = .systemRed
        button.image = nil
        button.knockout = try #require(albumSymbol(name, size: 12, weight: .bold))
        button.updateLayer()
        let layer = try #require(button.layer)
        #expect(layer.shadowOpacity == 0, "no shadow under the hole")
        #expect(layer.backgroundColor == nil, "nothing fills the hole from behind")
        button.highlight(true)
        button.updateLayer()
        #expect(layer.shadowOpacity == 0 && layer.animation(forKey: "press") == nil)
        button.highlight(false)

        // Paint the very image the button composes into a transparent bitmap.
        let pixels = 56
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                                   bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.size = NSSize(width: side, height: side)
        let image = CircleButton.knockoutImage(size: bitmap.size, color: .systemRed, glyph: try #require(button.knockout))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(in: NSRect(origin: .zero, size: bitmap.size))
        NSGraphicsContext.restoreGraphicsState()
        func alpha(_ x: Int, _ y: Int) -> CGFloat { bitmap.colorAt(x: x, y: y)?.alphaComponent ?? -1 }
        #expect(alpha(pixels / 2, pixels / 2) < 0.02, "the glyph's heart is a hole")
        for point in [(pixels / 2, 3), (pixels / 2, pixels - 4), (3, pixels / 2), (pixels - 4, pixels / 2)] {
            #expect(alpha(point.0, point.1) > 0.98, "the disc around it is opaque")
        }
        #expect(alpha(0, 0) == 0)

        button.knockout = nil
        button.updateLayer()
        #expect(layer.contents == nil && layer.backgroundColor != nil && layer.shadowOpacity > 0)
    }
}
#endif
