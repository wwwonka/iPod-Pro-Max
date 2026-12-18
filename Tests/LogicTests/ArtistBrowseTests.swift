import LibraryKit
import XCTest
@testable import AppLogic

@MainActor final class ArtistBrowseTests: XCTestCase {
    func testArtistPreferenceSurvivesReopeningWithoutChangingSongs() async throws {
        let fixture = try TestLibrary()
        defer { fixture.remove() }
        try fixture.open(["Sun", "Moon"])
        fixture.appearance.load(nil, store: fixture.store)
        fixture.appearance.toggleArtist("  BJÖRK ")
        try await PortablePreferences.shared.flush()
        let saved = try fixture.store.data.readChecked(PortableSettings.self, from: "settings.json")
        let reopened = ListAppearance()
        reopened.load(saved, store: fixture.store)
        XCTAssertEqual(reopened.favoriteArtists, [BrowseIndex.artistKey("Björk")])
        XCTAssertFalse(try fixture.store.cacheChecked().tracks.contains { $0.isFavorite == true })
        reopened.toggleArtist("Björk")
        try await PortablePreferences.shared.flush()
        XCTAssertEqual(try fixture.store.data.readChecked(PortableSettings.self, from: "settings.json")?.favoriteArtists, [])
    }

    func testOnlyFavoritesCountsEverySongEvenWhenOneArtistIsSelected() throws {
        let model = AppModel()
        model.session.library = .sample([.song("One", artist: "A"), .song("Two", artist: "A"),
                                         .song("Three", artist: "B"), .song("Four", artist: "C", favorite: true)])
        let navigation = model.navigation
        navigation.go(to: .artists)
        navigation.selectedGroups = ["C"]
        navigation.chooseBrowseOption(.onlyFavorites)
        XCTAssertEqual(model.shown.browseList?.displayed.map(\.id), [NamedGroup.allArtistsID])
        XCTAssertEqual(model.shown.browseList?.counter, "No items")
        XCTAssertEqual(model.shown.artists?.albums.count, 0)
        XCTAssertNil(model.shown.pane?.cover)
        model.appearance.toggleArtist("A")
        model.appearance.toggleArtist("B")
        XCTAssertEqual(model.shown.browseList?.displayed.map(\.id), [NamedGroup.allArtistsID, "A", "B"])
        XCTAssertEqual(model.shown.artists?.artist.count, 3)
        XCTAssertNil(model.shown.artists?.photoArtist)
        for (name, count) in [("A", 2), ("B", 1)] {
            navigation.selectedGroups = [name]
            XCTAssertEqual(model.shown.artists?.albums.flatMap(\.rows).count, count)
            XCTAssertEqual(model.shown.browseList?.counter, "3 songs")
            XCTAssertTrue(try XCTUnwrap(model.shown.artists?.artist.isFavoriteArtist))
        }
        model.appearance.toggleArtist("B")
        XCTAssertEqual(model.shown.browseSelection, [NamedGroup.allArtistsID])
        XCTAssertEqual(model.shown.artists?.artist.count, 2)
        model.appearance.toggleArtist("A")
        XCTAssertEqual(model.shown.browseList?.counter, "No items")
        navigation.chooseBrowseOption(.showAll)
        XCTAssertNil(model.shown.browseList?.counter)
        XCTAssertEqual(model.shown.browseList?.displayed.count, 4)
    }

    func testTheSectionFilterNarrowsTheArtistListAndTheAlbumsTogether() throws {
        let model = AppModel()
        model.session.library = .sample([.song("Blue", artist: "A", album: "First"), .song("Red", artist: "A", album: "First"),
                                         .song("Green", artist: "A", album: "Second"), .song("Bluer", artist: "B"),
                                         .song("Grey", artist: "C", genre: "Jazz")])
        let navigation = model.navigation
        navigation.go(to: .artists)
        navigation.selectedGroups = ["A"]
        XCTAssertNil(model.shown.browseList?.counter)
        XCTAssertEqual(model.shown.artists?.albums.flatMap(\.rows).count, 3)

        navigation.filter("blue", in: navigation.pageScope)
        let list = try XCTUnwrap(model.shown.browseList)
        XCTAssertEqual(list.displayed.map(\.id), [NamedGroup.allArtistsID, "A", "B"])
        XCTAssertEqual(list.displayed.map(\.count), [2, 1, 1])
        XCTAssertEqual(list.index.rowsByGroup["A"]?.map(\.title), ["Blue"], "dragging an artist takes what is shown")
        XCTAssertEqual(list.counter, "2 songs")
        XCTAssertEqual(model.shown.artists?.albums.flatMap(\.rows).map(\.title), ["Blue"])
        XCTAssertTrue(model.shown.browseList?.index.groups.sameStorage(as: list.index.groups) == true, "built once")
        let album = try XCTUnwrap(model.shown.artists?.albums.first)
        XCTAssertEqual(Set(model.shown.wholeRows(of: album).map(\.title)), ["Blue", "Red"], "a cover still dresses the whole album")

        // The artist picked has nothing left: All, until the filter goes.
        navigation.filter("jazz", in: navigation.pageScope)
        XCTAssertEqual(model.shown.browseSelection, [NamedGroup.allArtistsID])
        XCTAssertEqual(model.shown.artists?.albums.flatMap(\.rows).map(\.title), ["Grey"])
        XCTAssertEqual(model.shown.browseList?.counter, "1 song")
        navigation.filter("zzz", in: navigation.pageScope)
        XCTAssertEqual(model.shown.browseList?.displayed.map(\.id), [NamedGroup.allArtistsID])
        XCTAssertEqual(model.shown.browseList?.counter, "No items")
        XCTAssertEqual(model.shown.artists?.albums.count, 0)
        navigation.filter("", in: navigation.pageScope)
        XCTAssertEqual(model.shown.browseSelection, ["A"])
        XCTAssertEqual(model.shown.artists?.albums.flatMap(\.rows).count, 3)

        // With Only Favorites as well, and the same text: each is part of what the list is kept for.
        navigation.filter("blue", in: navigation.pageScope)
        model.appearance.toggleArtist("B")
        navigation.chooseBrowseOption(.onlyFavorites)
        XCTAssertEqual(model.shown.browseList?.displayed.map(\.id), [NamedGroup.allArtistsID, "B"])
        XCTAssertEqual(model.shown.browseList?.counter, "1 song")
        XCTAssertEqual(model.shown.artists?.albums.flatMap(\.rows).map(\.title), ["Bluer"])
        navigation.chooseBrowseOption(.showAll)
        XCTAssertEqual(model.shown.browseList?.displayed.count, 3)

        navigation.go(to: .classical)
        navigation.go(to: .artists)
        XCTAssertEqual(navigation.sectionFilter.text(in: navigation.pageScope), "")
        XCTAssertEqual(model.shown.browseList?.displayed.count, 4)
    }

    func testTheFilterAlsoNarrowsAShelfOfTheBrowseView() {
        let model = AppModel()
        model.session.library = .sample([.song("Aria", artist: "A", genre: "Classical"),
                                         .song("Fugue", artist: "B", genre: "Classical")])
        model.navigation.go(to: .classical)
        model.navigation.filter("fugue", in: model.navigation.pageScope)
        XCTAssertEqual(model.shown.browseList?.displayed.map(\.id), [NamedGroup.allArtistsID, "B"])
        XCTAssertEqual(model.shown.artists?.albums.flatMap(\.rows).map(\.title), ["Fugue"])
        XCTAssertEqual(model.shown.browseList?.counter, "1 song")
    }

    func testShelfSelectionsAndMenusAreIndependentOfSharedWidth() {
        let model = AppModel()
        model.session.library = .sample([.song("One", artist: "A", genre: "Classical"),
                                         .song("Two", artist: "B", genre: "Soundtrack")])
        for (page, title, artist) in [(SidebarItem.classical, "All Classical", "A"), (.soundtracks, "All Soundtracks", "B")] {
            model.navigation.go(to: page)
            XCTAssertEqual(model.shown.artists?.artist.displayName, title)
            XCTAssertEqual(model.shown.artists?.albums.first?.artist, artist)
            model.navigation.selectedGroups = [artist]
            model.navigation.chooseBrowseOption(.ascending)
        }
        model.navigation.go(to: .classical)
        XCTAssertEqual(model.navigation.selectedGroups, ["A"])
        model.navigation.go(to: .artists)
        XCTAssertEqual(model.navigation.browseOptions, .artistAlbums)
    }

    func testBrowseMenuAndSortBothDirections() {
        let options = AlbumBrowserOptions.artistAlbums
        let menu = AlbumBrowserMenu.browseItems(allTitle: "All Classical", options: options)
        XCTAssertEqual(menu.map(\.title), ["All Classical", "Only Favorites", "", "Sort Options"])
        XCTAssertEqual(menu[3].children.map(\.title), ["Title", "Genre", "Year", "Rating", "", "Ascending", "Descending"])
        XCTAssertEqual(menu[3].children.filter(\.checked).map(\.title), ["Year", "Descending"])
        let library = Library.sample([.song("Song")])
        let albums = [AlbumInfo(id: "a", title: "Alpha", year: "2020", genre: "Rock", rows: [], durationMs: 0, rating: 2),
                      AlbumInfo(id: "b", title: "Beta", year: "2010", genre: "Jazz", rows: [], durationMs: 0, rating: 5)]
        let index = BrowseIndex(groups: library.artists, albumsByGroup: ["Artist": albums], rowsByGroup: [:])
        let cache = ArtistSelectionCache()
        for key in [AlbumSortKey.title, .genre, .year, .rating] {
            var sort = options
            sort.primary = key
            let ascending = key == .title || key == .rating ? ["a", "b"] : ["b", "a"]
            for direction in [AlbumSortDirection.ascending, .descending] {
                sort.direction = direction
                let result = cache.group(library, index: index, selected: ["Artist"], options: sort)
                XCTAssertEqual(result?.albums.map(\.id), direction == .ascending ? ascending : Array(ascending.reversed()))
            }
        }
    }
}
