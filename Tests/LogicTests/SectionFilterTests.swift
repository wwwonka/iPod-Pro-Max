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
