@testable import AppLogic
import XCTest

final class AlbumBrowserMenuTests: XCTestCase {
    func testCollectionMenusRestoreOriginalOrder() {
        for playlist in [false, true] {
            var options = CollectionOptions()
            options.apply(.collection(.rating))
            options.apply(.descending)
            let sort = options.menu(playlist: playlist).last?.children ?? []
            XCTAssertEqual(sort.map(\.title), [playlist ? "Playlist Order" : "Album Order",
                                               "Title", "Artist", "Time", "Rating", "", "Ascending", "Descending"])
            XCTAssertEqual(sort.filter(\.checked).map(\.title), ["Rating", "Descending"])
            options.apply(.collection(.order))
            XCTAssertEqual(options, CollectionOptions())
        }
    }

    func testSongMenuReflectsHeaderAndHidesUnavailableColumns() {
        var sort = TrackListSort()
        sort.clickHeader(2, inPlaylist: false)
        for kind in [TrackListKind.allSongs, .recentMusic, .favorites] {
            let items = AlbumBrowserMenu.trackItems(kind: kind, favoritesOnly: false, sort: sort, visible: [0, 2])
            XCTAssertEqual(items.first?.title, kind == .favorites ? "All Favorites" : "All Songs")
            XCTAssertEqual(items.contains { $0.choice == .onlyFavorites }, kind != .favorites)
            XCTAssertEqual(items.last?.children.filter(\.checked).map(\.title), ["Title", "Ascending"])
        }
    }

    func testMenuStructureMatchesAppleMusicLayout() {
        let options = AlbumBrowserOptions(
            favoritesOnly: true,
            primary: .year,
            secondary: .artist,
            direction: .descending
        )
        let items = AlbumBrowserMenu.items(options: options, coverSize: 224)

        XCTAssertEqual(items.count, 5)
        XCTAssertEqual(items[0].title, "All Albums")
        XCTAssertEqual(items[0].checked, false)
        XCTAssertEqual(items[1].title, "Only Favorites")
        XCTAssertEqual(items[1].checked, true)
        XCTAssertTrue(items[2].isSeparator)

        let sortMenu = items[3]
        XCTAssertEqual(sortMenu.title, "Sort Options")
        // 5 primary + 1 separator + 5 secondary + 1 separator + 2 direction = 14 items (no "Then By" submenu)
        XCTAssertEqual(sortMenu.children.count, 14)

        let primaryItems = Array(sortMenu.children[0..<5])
        XCTAssertEqual(primaryItems.map(\.title), ["Title", "Artist", "Genre", "Year", "Album Rating"])
        XCTAssertEqual(primaryItems.map(\.checked), [false, false, false, true, false])
        XCTAssertTrue(primaryItems.allSatisfy(\.enabled))

        XCTAssertTrue(sortMenu.children[5].isSeparator)

        let secondaryItems = Array(sortMenu.children[6..<11])
        XCTAssertEqual(secondaryItems.map(\.title), ["Title", "Artist", "Genre", "Year", "Album Rating"])
        XCTAssertEqual(secondaryItems.map(\.checked), [false, true, false, false, false])
        XCTAssertEqual(secondaryItems.map(\.enabled), [true, true, true, false, true])

        XCTAssertTrue(sortMenu.children[11].isSeparator)

        let directionItems = Array(sortMenu.children[12..<14])
        XCTAssertEqual(directionItems.map(\.title), ["Ascending", "Descending"])
        XCTAssertEqual(directionItems.map(\.checked), [false, true])

        let viewOptions = items[4]
        XCTAssertEqual(viewOptions.title, "Show View Options")
        XCTAssertEqual(viewOptions.children.count, 1)
        let coverSizeMenu = viewOptions.children[0]
        XCTAssertEqual(coverSizeMenu.title, "Cover Size")
        XCTAssertEqual(coverSizeMenu.children.map(\.title), ["Small 128", "Medium 160", "Large 224", "Extra Large 280"])
        XCTAssertEqual(coverSizeMenu.children.map(\.checked), [false, false, true, false])
    }

    func testApplyChoiceUpdatesOptionsAndClearsCollidingSecondary() {
        var options = AlbumBrowserOptions(favoritesOnly: false, primary: .title, secondary: .artist, direction: .ascending)

        XCTAssertTrue(AlbumBrowserMenu.apply(.primary(.artist), to: &options))
        XCTAssertEqual(options.primary, .artist)
        XCTAssertNil(options.secondary)

        XCTAssertFalse(AlbumBrowserMenu.apply(.secondary(.artist), to: &options))
        XCTAssertTrue(AlbumBrowserMenu.apply(.secondary(.year), to: &options))
        XCTAssertEqual(options.secondary, .year)

        XCTAssertTrue(AlbumBrowserMenu.apply(.onlyFavorites, to: &options))
        XCTAssertTrue(options.favoritesOnly)
        XCTAssertTrue(AlbumBrowserMenu.apply(.descending, to: &options))
        XCTAssertEqual(options.direction, .descending)
    }

    func testPlaylistAndGameGridsShareTheMenuWithTheirOwnKeys() throws {
        let playlists = AlbumBrowserMenu.items(kind: .playlists, options: .standard(for: .playlists), coverSize: 160)
        XCTAssertEqual(playlists.map(\.title), ["All Playlists", "", "Sort Options", "Show View Options"])
        XCTAssertEqual(playlists[2].children.map(\.title),
                       ["Playlist Order", "Title", "Songs", "", "Title", "Songs", "", "Ascending", "Descending"])
        XCTAssertTrue(playlists[2].children[0].checked)
        XCTAssertEqual(playlists[2].children[4...5].map(\.enabled), [false, false], "Nothing ties in library order")
        var ordered = AlbumBrowserOptions.standard(for: .playlists)
        XCTAssertFalse(AlbumBrowserMenu.apply(.secondary(.title), to: &ordered))
        XCTAssertNil(ordered.secondary)
        XCTAssertTrue(AlbumBrowserMenu.apply(.primary(.songs), to: &ordered))
        XCTAssertTrue(AlbumBrowserMenu.apply(.secondary(.title), to: &ordered))
        let bySongs = AlbumBrowserMenu.items(kind: .playlists, options: ordered, coverSize: 160)[2].children
        XCTAssertEqual(bySongs[4...5].map(\.enabled), [true, false])
        XCTAssertEqual(bySongs[4...5].map(\.checked), [true, false])

        let games = AlbumBrowserMenu.items(kind: .games, options: .standard(for: .games), coverSize: 224)
        XCTAssertEqual(games.map(\.title), ["Sort Options", "Show View Options"])
        XCTAssertEqual(games[0].children.map(\.title), ["Title", "", "Ascending", "Descending"])
        XCTAssertEqual(games[1].children[0].children.filter(\.checked).map(\.title), ["Large 224"])
    }
}
