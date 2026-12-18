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

    private func controls(_ options: AlbumBrowserOptions = .artistAlbums, counter: String? = nil, icon: FavoriteIcon = .star,
                          favorite: Bool?, onToggle: @escaping () -> Void = {}) -> BrowseControls {
        BrowseControls(allTitle: "All Artists", options: options,
                       section: SectionControls(scope: .page("artists"), counter: counter, text: "", onText: { _ in }),
                       icon: icon, favorite: favorite, onToggle: onToggle, onChoice: { _ in })
    }

    private func header(width: CGFloat = 600) -> ArtistTitleView {
        let header = ArtistTitleView(frame: NSRect(x: 0, y: 0, width: width, height: ArtistLayoutMetrics.stickyHeaderHeight))
        header.configure(title: "Björk", summary: "2 ALBUMS, 104 SONGS", hasPlayableTracks: true, allowsPhotoSelection: true,
                         devices: [], busy: [], onPlay: {}, onShuffle: {}, onEnqueue: {}, onChoosePhoto: {}, onSend: { _ in })
        return header
    }

    @Test(arguments: [520.0, 900.0]) func sectionControlsTakeTheTopRightAboveTheArtistsButtons(width: Double) throws {
        let header = header(width: width)
        header.updateBrowse(controls(counter: "104 songs", favorite: true))
        header.layoutSubtreeIfNeeded()
        let section = header.section
        section.layoutSubtreeIfNeeded()
        #expect(section.frame.minY == 8 && section.frame.height == 18)
        #expect(header.bounds.width - section.frame.maxX == 10)
        #expect(!section.inTopRightPanelCorner, "no panel corner here")
        let loupe = header.convert(section.loupe.bounds, from: section.loupe)
        #expect(header.bounds.width - loupe.maxX == 10)
        let corners = section.loupe.corners
        #expect([corners.topLeft, corners.topRight, corners.bottomRight, corners.bottomLeft] == [3, 3, 3, 3])
        // Nothing of the heading collides with them, and it all stays inside the sticky header.
        let below = header.subviews.filter { $0 !== section && !$0.isHidden }
        #expect(below.count >= 6)
        for view in below {
            // The title's box starts a little higher than its letters; the round buttons are the visible shapes.
            let gap: CGFloat = view is NSButton ? 4 : 0
            #expect(view.frame.minY >= section.frame.maxY + gap, "\(type(of: view)) under the controls")
            #expect(view.frame.maxY <= header.bounds.height, "\(type(of: view)) past the header")
        }
        // The whole loupe takes clicks; below the top band the edge stays the scrollbar's.
        let host = NSView(frame: header.frame)
        host.addSubview(header)
        func hit(_ x: CGFloat, _ y: CGFloat) -> NSView? { header.hitTest(header.convert(NSPoint(x: x, y: y), to: host)) }
        for x in [loupe.minX + 0.5, loupe.midX, loupe.maxX - 0.5] {
            for y in [loupe.minY + 0.5, loupe.maxY - 0.5] {
                #expect(hit(x, y) === section.loupe, "at \(x), \(y)")
            }
        }
        #expect(hit(width - 4, 60) == nil)
        section.openFilter()
        header.layoutSubtreeIfNeeded()
        section.layoutSubtreeIfNeeded()
        #expect(header.bounds.width - header.convert(section.filterView.bounds, from: section.filterView).maxX == 10)
    }

    @Test func individualFavoriteAndPersistentFilter() {
        let header = header()
        var toggled = false
        var options = AlbumBrowserOptions.artistAlbums
        options.favoritesOnly = true
        for value: Bool? in [true, false, nil] {
            header.updateBrowse(controls(options, counter: "No items", favorite: value, onToggle: { toggled.toggle() }))
            header.layoutSubtreeIfNeeded()
            header.section.layoutSubtreeIfNeeded()
            #expect(header.favorite.isHidden == (value == nil))
            #expect((header.favorite.fill != nil) == (value == true))
            if value != nil {
                #expect((header.favorite.knockout != nil) == (value == true))
                #expect((header.favorite.image != nil) == (value == false))
            }
            #expect(header.section.counterClip.frame.maxX <= header.section.menuButton.frame.minX)
            #expect(header.section.counterText == "No items")
            #expect(header.section.menuButton.subviews.compactMap { $0 as? NSImageView }.allSatisfy { $0.contentTintColor == .controlAccentColor })
            if value == true { header.favorite.performClick(nil) }
        }
        #expect(toggled)
    }

    @Test func markingRightAfterAPressLeavesNoShadowUnderTheHole() throws {
        let header = header()
        func show(marked: Bool) {
            header.updateBrowse(controls(icon: .heart, favorite: marked))
            header.layoutSubtreeIfNeeded()
        }
        show(marked: false)
        header.favorite.updateLayer()
        let layer = try #require(header.favorite.layer)
        header.favorite.highlight(true)
        header.favorite.highlight(false)
        #expect(layer.shadowOpacity > 0)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            #expect(layer.animation(forKey: "press") != nil, "the release is still fading the shadow")
        }
        show(marked: true)
        // Before the next display as much as after it.
        for _ in 0..<2 {
            #expect(layer.animation(forKey: "press") == nil)
            #expect(layer.shadowOpacity == 0 && layer.shadowPath == nil)
            header.favorite.updateLayer()
        }
        show(marked: false)
        header.favorite.updateLayer()
        #expect(layer.shadowOpacity > 0 && layer.shadowPath != nil)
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
