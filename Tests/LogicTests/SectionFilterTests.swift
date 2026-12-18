import LibraryKit
import XCTest
@testable import AppLogic

@MainActor final class SectionFilterTests: XCTestCase {
    func testCounterWordsEachUnitAndOnlyShowsWhileFiltering() {
        XCTAssertEqual(SectionCounter.text(0, .songs), "No items")
        XCTAssertEqual(SectionCounter.text(1, .songs), "1 song")
        XCTAssertEqual(SectionCounter.text(104, .songs), "104 songs")
        XCTAssertEqual(SectionCounter.text(1, .playlists), "1 playlist")
        XCTAssertEqual(SectionCounter.text(2, .playlists), "2 playlists")
        XCTAssertEqual(SectionCounter.text(1, .games), "1 game")
        XCTAssertEqual(SectionCounter.text(3, .games), "3 games")
        XCTAssertEqual(SectionCounter.text(0, .games), "No items")
        XCTAssertNil(SectionCounter.shown(3, .songs, query: ""))
        XCTAssertNil(SectionCounter.shown(3, .songs, query: "   "))
        XCTAssertEqual(SectionCounter.shown(3, .songs, query: "a"), "3 songs")
        XCTAssertEqual(SectionCounter.shown(0, .songs, query: "", favoritesOnly: true), "No items")
    }

    func testEachScopeKeepsItsFilterUntilThePageChanges() {
        let model = AppModel()
        model.session.library = .sample([.song("One")])
        let navigation = model.navigation
        navigation.go(to: .albums)
        let grid = navigation.pageScope
        XCTAssertEqual(grid, .page("albums"))
        XCTAssertEqual(navigation.sectionScope, grid)
        navigation.search = "global"
        navigation.filter("abc", in: grid)

        // The grid behind an album page keeps its filter; the page has its own.
        navigation.open(album: "x")
        XCTAssertEqual(navigation.sectionScope, .album("x"))
        XCTAssertEqual(navigation.sectionFilter.text(in: navigation.sectionScope), "")
        navigation.filter("detail", in: navigation.sectionScope)
        navigation.filterFavoritesOnly(true, in: navigation.sectionScope)
        XCTAssertEqual(navigation.sectionFilter.text(in: grid), "abc")
        navigation.go(to: .albums)
        XCTAssertNil(navigation.album)
        XCTAssertEqual(navigation.sectionFilter.text(in: grid), "abc")
        XCTAssertEqual(navigation.sectionFilter.text(in: .album("x")), "")
        XCTAssertFalse(navigation.sectionFilter.favoritesOnly(in: .album("x")))

        navigation.go(to: .games)
        XCTAssertEqual(navigation.sectionFilter.text(in: grid), "", "another page starts unfiltered")
        XCTAssertEqual(navigation.search, "global", "the window's search is apart")

        navigation.filter("abc", in: navigation.pageScope)
        navigation.go(backTo: navigation.place, selecting: "One")
        XCTAssertEqual(navigation.sectionFilter.text(in: navigation.pageScope), "", "a revealed song is not filtered out")

        navigation.go(to: .playlist("p"))
        XCTAssertEqual(navigation.pageScope, .playlist("p"))
    }

    func testAFilterChangeIsAnnouncedOnceAndSpacesAreNoQuery() {
        let model = AppModel()
        var changes = 0
        let observation = model.navigation.didChange.observe { changes += 1 }
        defer { _ = observation }
        model.navigation.filter("  ", in: model.navigation.pageScope)
        model.navigation.filter("  ", in: model.navigation.pageScope)
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(model.navigation.sectionFilter.query(in: model.navigation.pageScope), "")
    }

    func testAlbumsGridHoldsTheMatchingSongsAndCountsThem() async throws {
        let model = AppModel()
        let fixture = try TestLibrary(in: model)
        defer { fixture.remove() }
        var one = LibraryTrack(path: "1.m4a", title: "One", artist: "A", album: "Alpha", genre: "Jazz", fileExtension: "m4a")
        one.composer = "Ravel"
        let two = LibraryTrack(path: "2.m4a", title: "Two", artist: "A", album: "Alpha", genre: "Rock", fileExtension: "m4a")
        let three = LibraryTrack(path: "3.m4a", title: "Three", artist: "B", album: "Beta", genre: "Rock", fileExtension: "m4a")
        let cache = PortableLibraryCache(tracks: [one, two, three])
        try fixture.store.register(name: "Test")
        try fixture.store.save(cache)
        fixture.session.install(LoadedPortableLibrary(store: fixture.store, cache: cache, configured: true),
                                indexed: Library.portable(cache, source: ""))
        let navigation = model.navigation
        navigation.go(to: .albums)
        model.albumBrowser.set(AlbumBrowserOptions())
        let all = model.shown.musicGrid(matching: "")
        XCTAssertNil(all.counter)
        XCTAssertEqual(all.items.map { $0.rows.count }, [2, 1])

        navigation.filter("ravel", in: navigation.pageScope)
        let ravel = model.shown.musicGrid(matching: "")
        XCTAssertEqual(ravel.items.map(\.title), ["Alpha"])
        XCTAssertEqual(ravel.items.first?.rows.map(\.title), ["One"], "only what matches plays")
        XCTAssertEqual(ravel.counter, "1 song")
        XCTAssertTrue(model.shown.musicGrid(matching: "").items.sameStorage(as: ravel.items), "no reload on a redraw")
        XCTAssertEqual(model.shown.albums.first { $0.title == "Alpha" }?.rows.count, 2, "the page keeps the whole album")

        navigation.filter("rock", in: navigation.pageScope)
        XCTAssertEqual(model.shown.musicGrid(matching: "").counter, "2 songs")
        XCTAssertEqual(model.shown.musicGrid(matching: "beta").items.map(\.title), ["Beta"], "the window's search applies too")
        XCTAssertEqual(model.shown.musicGrid(matching: "beta").counter, "1 song")

        navigation.filter("zzz", in: navigation.pageScope)
        let none = model.shown.musicGrid(matching: "")
        XCTAssertTrue(none.items.isEmpty)
        XCTAssertEqual(none.counter, "No items")
        XCTAssertEqual(none.cover?.message, "No albums match “zzz”.")

        navigation.filter("", in: navigation.pageScope)
        model.albumBrowser.set(AlbumBrowserOptions(favoritesOnly: true))
        XCTAssertEqual(model.shown.musicGrid(matching: "").counter, "No items")
        model.session.setFavorite(true, ids: [two.id.uuidString])
        _ = try await fixture.saved()
        XCTAssertEqual(model.shown.musicGrid(matching: "").counter, "2 songs")
        _ = try await fixture.saved()
    }

    func testAtRestAndOnRedrawsTheGridWalksNoAlbumAgain() async throws {
        let model = AppModel()
        let fixture = try TestLibrary(in: model)
        defer { fixture.remove() }
        try fixture.open(["One", "Two", "Three"])
        let navigation = model.navigation
        navigation.go(to: .albums)
        for _ in 0..<3 { XCTAssertNil(model.shown.musicGrid(matching: "").counter) }
        XCTAssertEqual(model.shown.songTotal.passes, 0, "no counter, nothing added up")
        XCTAssertTrue(model.shown.wholeAlbums.isEmpty, "no filter, the grid's albums are whole")

        navigation.filter("o", in: navigation.pageScope)
        let first = model.shown.musicGrid(matching: "")
        for _ in 0..<3 {
            let again = model.shown.musicGrid(matching: "")
            XCTAssertTrue(again.items.sameStorage(as: first.items), "not filtered again")
            XCTAssertEqual(again.counter, first.counter)
        }
        XCTAssertEqual(model.shown.songTotal.passes, 1)
        XCTAssertFalse(model.shown.wholeAlbums.isEmpty)
        navigation.filter("two", in: navigation.pageScope)
        _ = model.shown.musicGrid(matching: "")
        _ = model.shown.musicGrid(matching: "")
        XCTAssertEqual(model.shown.songTotal.passes, 2, "a new query is added up once")
        _ = try await fixture.saved()
    }

    func testTheBrowseFilterMatchesEachSongOnce() throws {
        let library = Library.sample([.song("Blue", artist: "A", album: "First"), .song("Red", artist: "A", album: "Second"),
                                      .song("Bluer", artist: "B")])
        var matched: [String] = []
        let narrowed = library.filtering(library.artistBrowse) { row in
            matched.append(row.title)
            return row.title.hasPrefix("Blue")
        }
        XCTAssertEqual(matched.sorted(), ["Blue", "Bluer", "Red"])
        XCTAssertEqual(narrowed.groups.map(\.id), ["A", "B"])
        XCTAssertEqual(narrowed.albumsByGroup["A"]?.map(\.title), ["First"])
        XCTAssertEqual(narrowed.albumsByGroup["A"]?.flatMap(\.rows).map(\.title), ["Blue"])
        XCTAssertEqual(narrowed.rowsByGroup["A"]?.map(\.title), ["Blue"])
    }

    func testAQueryThatGrowsOnlyLooksThroughWhatItKept() {
        var narrowing = SectionNarrowing<[String]>()
        let songs = ["Blue", "Black", "Bluer", "Red"]
        var scanned: [Int] = []
        func filter(_ query: String, in source: [String] = songs, revision: Int = 1) -> [String] {
            narrowing.filter(source, revision: revision, query: query, same: { $0.sameStorage(as: $1) }) { candidates in
                scanned.append(candidates.count)
                return candidates.filter { $0.lowercased().contains(query.lowercased()) }
            }
        }
        XCTAssertEqual(filter("Bl"), ["Blue", "Black", "Bluer"])
        XCTAssertEqual(filter("blu"), ["Blue", "Bluer"])
        XCTAssertEqual(filter("BLU"), ["Blue", "Bluer"], "the same words: nothing to do")
        XCTAssertEqual(scanned, [4, 3])
        XCTAssertEqual(filter("bl"), ["Blue", "Black", "Bluer"], "a letter removed starts over")
        XCTAssertEqual(filter("red"), ["Red"])
        XCTAssertEqual(filter("red", revision: 2), ["Red"], "the library changed")
        XCTAssertEqual(filter("reds", in: ["Reds"], revision: 2), ["Reds"], "another source")
        XCTAssertEqual(scanned, [4, 3, 4, 4, 4, 1])
        XCTAssertEqual(filter(""), songs)
        XCTAssertEqual(filter("red"), ["Red"])
        XCTAssertEqual(scanned.last, 4, "cleared, then typed again")
    }

    func testTypingNarrowsTheBrowseListAsAFreshQueryWould() {
        let model = AppModel()
        model.session.library = .sample([.song("Blue", artist: "A", album: "First"), .song("Black", artist: "A", album: "First"),
                                         .song("Bluer", artist: "B"), .song("Red", artist: "C")])
        let navigation = model.navigation
        navigation.go(to: .artists)
        for query in ["bl", "blu", "blue", "bluer"] {
            navigation.filter(query, in: navigation.pageScope)
            _ = model.shown.browseList
        }
        XCTAssertEqual(model.shown.browseList?.displayed.map(\.id), [NamedGroup.allArtistsID, "B"])
        XCTAssertEqual(model.shown.browseList?.counter, "1 song")
        navigation.filter("bl", in: navigation.pageScope)
        XCTAssertEqual(model.shown.browseList?.displayed.map(\.count), [3, 2, 1])
        XCTAssertEqual(model.shown.artists?.albums.flatMap(\.rows).map(\.title).sorted(), ["Black", "Blue", "Bluer"])
    }

    func testPlaylistsGridFiltersByNameAndCountsWhatItShows() async throws {
        let model = AppModel()
        let fixture = try TestLibrary(in: model)
        defer { fixture.remove() }
        try fixture.open(["A"])
        _ = model.session.createPlaylist(base: "Road Trip")
        _ = model.session.createPlaylist(base: "Sleep")
        let folder = model.session.createPlaylist(base: "Folder", isFolder: true)
        let navigation = model.navigation
        navigation.go(to: .allPlaylists)
        XCTAssertNil(model.shown.musicGrid(matching: "").counter)
        navigation.filter("road", in: navigation.pageScope)
        XCTAssertEqual(model.shown.musicGrid(matching: "").items.map(\.title), ["Road Trip"])
        XCTAssertEqual(model.shown.musicGrid(matching: "").counter, "1 playlist")
        navigation.filter("zzz", in: navigation.pageScope)
        XCTAssertEqual(model.shown.musicGrid(matching: "").counter, "No items")
        XCTAssertEqual(model.shown.musicGrid(matching: "").cover?.message, "No playlists or folders match “zzz”.")
        navigation.open(playlistFolder: folder)
        XCTAssertEqual(navigation.sectionFilter.text(in: navigation.pageScope), "", "a folder is another grid")
        navigation.filter("x", in: navigation.pageScope)
        navigation.closeDetail()
        XCTAssertEqual(navigation.sectionFilter.text(in: navigation.pageScope), "")
        _ = try await fixture.saved()
    }

    func testFilterFindsGenreAndComposerAndFollowsRescansAndEdits() throws {
        var fugue = LibraryTrack.song("Fugue", artist: "Glenn", album: "Keys", genre: "Baroque")
        fugue.composer = "Jöhann Bach"
        fugue.durationMs = 60_000
        var waltz = LibraryTrack.song("Waltz", artist: "Glenn", album: "Keys", genre: "Romantic")
        waltz.composer = "Chopin"
        waltz.durationMs = 120_000
        var guest = LibraryTrack.song("Guest", artist: "Visitor", album: "Mix")
        guest.albumArtist = "Various Artists"
        let library = Library.sample([fugue, waltz, guest])
        func titles(_ library: Library, _ query: String) -> [String] {
            guard let match = library.filterMatch(query) else { return [] }
            return library.allRows.filter(match).map(\.title).sorted()
        }
        XCTAssertNil(library.filterMatch("  "))
        XCTAssertEqual(titles(library, "johann"), ["Fugue"], "composer, without accents or case")
        XCTAssertEqual(titles(library, "BAROQUE"), ["Fugue"])
        XCTAssertEqual(titles(library, "keys"), ["Fugue", "Waltz"])
        XCTAssertEqual(titles(library, "various"), ["Guest"], "album artist")
        XCTAssertEqual(titles(library, "nothing"), [])

        let kept = library.filtering(library.albums, matching: try XCTUnwrap(library.filterMatch("chopin")))
        XCTAssertEqual(kept.map(\.title), ["Keys"])
        XCTAssertEqual(kept.first?.rows.map(\.title), ["Waltz"])
        XCTAssertEqual(kept.first?.durationMs, 120_000)

        var edited = fugue
        edited.composer = "Vivaldi"
        edited.genre = "Concerto"
        let updated = library.updatingMetadata([edited], savedArtworkKey: nil)
        XCTAssertEqual(titles(updated, "johann"), [])
        XCTAssertEqual(titles(updated, "baroque"), [])
        XCTAssertEqual(titles(updated, "vivaldi"), ["Fugue"])
        XCTAssertEqual(titles(updated, "concerto"), ["Fugue"])
        XCTAssertEqual(titles(updated, "chopin"), ["Waltz"], "the other songs keep theirs")

        XCTAssertEqual(titles(.sample([waltz]), "johann"), [], "a rescan drops what left")
        XCTAssertEqual(titles(.sample([edited, waltz]), "vivaldi"), ["Fugue"])
    }
}
