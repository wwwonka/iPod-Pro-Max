#if os(macOS)
import AppKit
import AppLogic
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
            #expect(header.counter.frame.maxX < header.filter.frame.minX)
            #expect(header.counter.stringValue == "No items")
            #expect(header.filter.subviews.compactMap { $0 as? NSImageView }.allSatisfy { $0.contentTintColor == .controlAccentColor })
            if value == true { header.favorite.performClick(nil) }
        }
        #expect(toggled)
    }
}
#endif
