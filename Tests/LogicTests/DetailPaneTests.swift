import AppLogic
import LibraryKit
import XCTest

/// What each page shows, asked the way the app asks it.
@MainActor final class DetailPaneTests: XCTestCase {
    private func pane(_ page: SidebarItem, _ library: Library) -> DetailPane {
        DetailPane(page: page, library: library, albums: library.albums)
    }

    func testAnEmptyLibraryExplainsEveryPage() {
        let library = Library.sample([])
        let titles: [(SidebarItem, String)] = [
            (.music, "No Music Yet"), (.artists, "No Music Yet"), (.favorites, "No Favorites Yet"), (.recentMusic, "Nothing Added Recently"),
            (.albums, "No Albums Yet"), (.soundtracks, "No Soundtracks Yet"), (.classical, "No Classical Yet"),
            (.podcasts, "No Podcasts Yet"), (.audiobooks, "No Audiobooks Yet"), (.movies, "No Movies Yet"),
            (.videoPlaylist("x"), "Empty Video Playlist"), (.device("gone"), "No iPod"), (.contacts, "Coming Soon"),
        ]
        for (page, title) in titles {
            XCTAssertEqual(pane(page, library).cover?.title, title)
            XCTAssertFalse(pane(page, library).tableActive, "\(page): a covered table must not take clicks")
        }
    }

    func testSongsShowInALiveTable() {
        let songs = pane(.music, .sample([.song("A"), .song("B")]))
        XCTAssertNil(songs.cover)
        XCTAssertTrue(songs.tableActive)
        XCTAssertEqual(songs.rows?.count, 2)
        XCTAssertEqual(songs.listKind, .allSongs)
    }

    func testArtistsKeepsTheTableAsleepUntilAnArtistIsPicked() {
        let byArtist = pane(.artists, .sample([.song("A")]))
        XCTAssertNil(byArtist.rows)
        XCTAssertFalse(byArtist.tableActive)
        XCTAssertEqual(byArtist.cover?.title, "Select an Artist")
    }

    func testNothingCoversThePickedArtist() {
        let library = Library.sample([.song("A")])
        let picked = DetailPane(page: .artists, library: library, albums: [], artistSelected: true)
        XCTAssertNil(picked.cover)
        XCTAssertFalse(picked.tableActive)
        XCTAssertNil(picked.rows)
    }

    func testOnlyFavoritesShowInFavorites() {
        let favorites = pane(.favorites, .sample([.song("Liked", favorite: true), .song("Other")]))
        XCTAssertEqual(favorites.rows?.map(\.title), ["Liked"])
        XCTAssertNil(favorites.cover)
    }

    func testAlbumPageShowsItsSongsOnceAnAlbumIsOpen() {
        let library = Library.sample([.song("A", album: "One"), .song("B", album: "Two")])
        XCTAssertFalse(pane(.albums, library).tableActive)
        let stale = DetailPane(page: .albums, library: library,
                               selectedAlbumID: "missing-album", albums: library.albums)
        XCTAssertFalse(stale.tableActive)
        XCTAssertNil(stale.rows)
        let open = DetailPane(page: .albums, library: library,
                              selectedAlbumID: library.albums[1].id, albums: library.albums)
        XCTAssertTrue(open.tableActive)
        XCTAssertEqual(open.rows?.map(\.title), ["B"])
    }

    func testAFolderGathersItsPlaylistsAndNumbersThemAgain() {
        let songs: [LibraryTrack] = [.song("A"), .song("B"), .song("C")]
        let folder = LibraryPlaylist(name: "Folder", trackIDs: [], isFolder: true)
        let first = LibraryPlaylist(name: "1", trackIDs: [songs[2].id, songs[0].id], parentID: folder.id)
        let second = LibraryPlaylist(name: "2", trackIDs: [songs[1].id], parentID: folder.id)
        let page = pane(.playlist(folder.id.uuidString), .sample(songs, playlists: [folder, first, second]))
        XCTAssertEqual(page.rows?.map(\.title), ["C", "A", "B"])
        XCTAssertEqual(page.rows?.map(\.number), ["1", "2", "3"])
        XCTAssertNil(page.cover)
        XCTAssertTrue(page.tableActive)
    }

    func testEmptyPlaylistsSayWhatTheyAre() {
        let folder = LibraryPlaylist(name: "Folder", trackIDs: [], isFolder: true)
        let plain = LibraryPlaylist(name: "Plain", trackIDs: [])
        let library = Library.sample([.song("A")], playlists: [folder, plain])
        XCTAssertEqual(pane(.playlist(folder.id.uuidString), library).cover, PlaylistKind.folder.emptyState)
        XCTAssertEqual(pane(.playlist(plain.id.uuidString), library).cover, PlaylistKind.standard.emptyState)
        let subscribed = DetailPane(page: .playlist("gone"), library: library, albums: [],
                                    isSubscribed: { _ in true }, subscriptionIsEmpty: { _ in true })
        XCTAssertEqual(subscribed.cover, PlaylistKind.subscribed.emptyState)
    }

    func testASearchIsOnlyBlamedWhenItHidesSongs() {
        let full = pane(.music, .sample([.song("A")])), empty = pane(.music, .sample([]))
        XCTAssertEqual(full.search(" zzz ", hiding: []), "zzz")
        XCTAssertNil(full.search("  ", hiding: []), "no search")
        XCTAssertNil(full.search("a", hiding: full.rows), "songs are left")
        XCTAssertNil(empty.search("zzz", hiding: []), "the page was empty before the search")
    }
}
