@testable import AppLogic
import LibraryKit
import XCTest

extension Library {
    static func sample(_ tracks: [LibraryTrack], playlists: [LibraryPlaylist] = []) -> Library {
        portable(PortableLibraryCache(tracks: tracks, playlists: playlists), source: "test")
    }
}

extension LibraryTrack {
    static func song(_ title: String, artist: String = "Artist", album: String = "Album", genre: String? = nil,
                     favorite: Bool = false, day: Double = 0) -> LibraryTrack {
        LibraryTrack(path: "/\(title)", title: title, artist: artist, album: album, genre: genre, fileExtension: "mp3",
                     isFavorite: favorite, dateAdded: Date(timeIntervalSince1970: day * 86_400))
    }
}

final class LibraryTests: XCTestCase {
    func testRecentlyAddedPutsNewestDaysFirstAndKeepsAlbumsTogether() {
        let library = Library.sample([.song("Old", album: "First", day: 1), .song("New", album: "Second", day: 5),
                                      .song("Added later", album: "First", day: 9)])
        XCTAssertEqual(library.recentRows.map(\.title), ["Added later", "New", "Old"])
        XCTAssertEqual(library.recentAlbums.map(\.title), ["First", "Second"], "an album is as recent as its newest song")
        XCTAssertEqual(library.recentAlbums.first?.rows.count, 2)
    }

    func testASongWithoutAnAlbumShowsNone() {
        let library = Library.sample([LibraryTrack(path: "/a", title: "A", artist: "Artist", fileExtension: "m4a")])
        XCTAssertEqual(library.allRows.first?.album, "")
        XCTAssertEqual(library.albums.first?.rows.first?.album, "")
    }

    func testAnArtistsVideosAreGroupedOnTheirPageButAreNoAlbum() {
        let album = LibraryTrack.song("Song", album: "Album")
        var clip = LibraryTrack(path: "/clip", title: "Clip", artist: "Artist", fileExtension: "m4a",
                                sourcePluginID: "youtube-music", sourceTrackID: "1")
        let library = Library.sample([album, clip])
        XCTAssertEqual(library.albumsByArtist["Artist"]?.map(\.title).sorted(), ["Album", "Videos"])
        XCTAssertEqual(library.artists.first?.albumCount, 1)
        XCTAssertEqual(library.albums.map(\.title), ["Album"])
        XCTAssertEqual(library.recentRows.count, 2)

        clip.album = "Album"
        let edited = library.updatingMetadata([clip], savedArtworkKey: nil)
        XCTAssertEqual(edited.albumsByArtist["Artist"]?.map(\.title), ["Album"], "given an album, it is a song like the others")
        XCTAssertEqual(edited.albums.first?.rows.count, 2)
    }

    func testGenresFillTheShelves() {
        let library = Library.sample([.song("A", album: "Film", genre: "Bande originale"),
                                      .song("B", album: "Opera", genre: "Opéra"), .song("C", album: "Pop", genre: "Pop")])
        XCTAssertEqual(library.shelfAlbums[.soundtracks]?.map(\.title), ["Film"])
        XCTAssertEqual(library.shelfAlbums[.classical]?.map(\.title), ["Opera"])
        XCTAssertEqual(library.browse(for: .classical)?.groups.map(\.count), [1])
        XCTAssertNil(library.browse(for: .albums))
    }

    func testAFavoriteIsUpdatedEverywhereItShows() {
        let song = LibraryTrack.song("A")
        var library = Library.sample([song], playlists: [LibraryPlaylist(name: "P", trackIDs: [song.id])])
        library.applyFavorite(true, ids: [song.id.uuidString])
        XCTAssertEqual(library.favoriteRows.map(\.title), ["A"])
        XCTAssertEqual(library.rowsByPlaylist.values.first?.first?.isFavorite, true)
        XCTAssertEqual(library.albums.first?.rows.first?.isFavorite, true)
        library.applyFavorite(false, ids: [song.id.uuidString])
        XCTAssertTrue(library.favoriteRows.isEmpty)
    }

    func testAPlaylistEditReindexesWithoutTouchingTheSongs() {
        let songs: [LibraryTrack] = [.song("A"), .song("B")]
        var playlist = LibraryPlaylist(name: "P", trackIDs: [songs[0].id])
        let library = Library.sample(songs, playlists: [playlist])
        playlist.trackIDs = [songs[1].id, songs[0].id]
        let edited = library.reindexingPlaylists(from: PortableLibraryCache(tracks: songs, playlists: [playlist]))
        XCTAssertEqual(edited.rowsByPlaylist[playlist.id.uuidString]?.map(\.title), ["B", "A"])
        XCTAssertEqual(edited.rowsByPlaylist[playlist.id.uuidString]?.map(\.number), ["1", "2"])
        XCTAssertTrue(edited.allRows.sameStorage(as: library.allRows), "the song table must not reload")
    }

    func testSelectingArtistsMergesTheirAlbums() {
        let library = Library.sample([.song("A", artist: "One", album: "X"), .song("B", artist: "Two", album: "Y"),
                                      .song("C", artist: "Three", album: "Z")])
        let selection = ArtistSelectionCache()
        XCTAssertNil(selection.group(library, selected: []))
        XCTAssertEqual(selection.group(library, selected: ["One"])?.photoArtist, "One")
        let two = selection.group(library, selected: ["One", "Two"])
        XCTAssertEqual(two?.artist.id, "2 Artists")
        XCTAssertEqual(two?.albums.map(\.title), ["X", "Y"])
        XCTAssertNil(two?.photoArtist)
        XCTAssertEqual(selection.group(library, selected: [NamedGroup.allArtistsID])?.albums.count, 3)
    }

    /// Photos arrive one by one while the user is choosing songs on the page.
    func testAnArtistPhotoDoesNotRebuildTheAlbumsShown() throws {
        let library = Library.sample([.song("A", artist: "One", album: "X"), .song("B", artist: "Two", album: "Y")])
        let selection = ArtistSelectionCache()
        let shown = try XCTUnwrap(selection.group(library, selected: ["One"]))
        let photo = URL(fileURLWithPath: "/photo.jpg")
        let next = try XCTUnwrap(selection.group(library.withArtistPhotos { _ in photo }, selected: ["One"]))
        XCTAssertEqual(next.artist.photo, photo)
        XCTAssertTrue(next.albums.sameStorage(as: shown.albums))
        let other = Library.sample([.song("C", artist: "One", album: "Z")])
        XCTAssertEqual(selection.group(other, selected: ["One"])?.albums.map(\.title), ["Z"])
    }

    func testArtistAlbumsArriveAfterFastInitialSelection() {
        let library = Library.sample([.song("A", artist: "One", album: "X"), .song("B", artist: "Two", album: "Y")])
        let index = BrowseIndex(groups: library.artists, albumsByGroup: [:], rowsByGroup: [:])
        let selection = ArtistSelectionCache()
        XCTAssertEqual(selection.group(library, index: index, selected: ["One"])?.albums.map(\.id), [])

        let loaded = BrowseIndex(groups: library.artists,
                                 albumsByGroup: ["One": [AlbumInfo(id: "x", title: "X", year: "", rows: [library.allRows[0]], durationMs: 0)],
                                                 "Two": [AlbumInfo(id: "y", title: "Y", year: "", rows: [library.allRows[1]], durationMs: 0)]],
                                 rowsByGroup: [:])
        XCTAssertEqual(selection.group(library, index: loaded, selected: ["One"])?.albums.map(\.id), ["x"])
        XCTAssertEqual(selection.group(library, index: loaded, selected: ["Two"])?.albums.map(\.id), ["y"])
    }

    func testTrackInfoEditsEachFileOnce() {
        let rows = Library.sample([.song("A"), .song("B")]).allRows
        var online = rows[0]
        online.id = "online"; online.path = nil
        XCTAssertEqual(TrackInfoSelection.songs([rows, [rows[0], online]]).map(\.title), ["A", "B"])
        XCTAssertEqual(TrackInfoSelection.title(count: 1), "Track Info")
        XCTAssertEqual(TrackInfoSelection.title(count: 12), "Track Info (12 Tracks)")
    }

    func testDurations() {
        XCTAssertEqual(formatDuration(65_000), "1:05")
        XCTAssertNil(formattedAlbumDuration(durationMs: 30_000, fullUnits: true))
        XCTAssertEqual(formattedAlbumDuration(durationMs: 61 * 60_000, fullUnits: true), "1 hour, 1 minute")
        XCTAssertEqual(formattedAlbumDuration(durationMs: 125 * 60_000, fullUnits: false), "2 hr 5 min")
    }
}

@MainActor final class SearchCacheTests: XCTestCase {
    func testSearchIgnoresCaseAndAccentsInTitleArtistAndAlbum() {
        let rows = Library.sample([.song("Été"), .song("B", artist: "Beyoncé"), .song("C", album: "Noël")]).allRows
        let cache = SearchCache()
        XCTAssertEqual(cache.filter(rows, query: "ete").map(\.title), ["Été"])
        XCTAssertEqual(cache.filter(rows, query: "BEYONCE").map(\.title), ["B"])
        XCTAssertEqual(cache.filter(rows, query: "noel").map(\.title), ["C"])
    }

    func testTheSameArrayComesBackSoTheTableDoesNotReload() {
        let rows = Library.sample([.song("Alpha"), .song("Alphabet"), .song("Beta")]).allRows
        let cache = SearchCache()
        XCTAssertTrue(cache.filter(rows, query: "").sameStorage(as: rows))
        let found = cache.filter(rows, query: "alpha")
        XCTAssertEqual(found.count, 2)
        XCTAssertTrue(cache.filter(rows, query: "alpha").sameStorage(as: found))
        XCTAssertEqual(cache.filter(rows, query: "alphab").map(\.title), ["Alphabet"], "typing on narrows the search")
        XCTAssertEqual(cache.filter(rows, query: "bet").count, 2, "a new search starts over")
    }

    func testAnotherListIsSearchedFromTheStart() {
        let first = Library.sample([.song("Alpha"), .song("Beta")]).allRows
        let second = Library.sample([.song("Gamma"), .song("Alpine")]).allRows
        let cache = SearchCache()
        XCTAssertEqual(cache.filter(first, query: "alp").map(\.title), ["Alpha"])
        XCTAssertEqual(cache.filter(second, query: "alpi").map(\.title), ["Alpine"])
    }

    func testAnArtistKeepsOnlyTheAlbumsWithSongsFound() {
        let library = Library.sample([.song("Alpha", album: "One"), .song("Beta", album: "One"), .song("Gamma", album: "Two")])
        let albums = Dictionary(grouping: library.allRows, by: \.album).sorted { $0.key < $1.key }
            .map { AlbumInfo(id: $0.key, title: $0.key, year: "", rows: $0.value, durationMs: 0) }
        var search = AlbumSongSearch()
        XCTAssertTrue(search.filter(albums, query: " ").sameStorage(as: albums))
        let found = search.filter(albums, query: "alph")
        XCTAssertEqual(found.map(\.title), ["One"])
        XCTAssertEqual(found.first?.rows.map(\.title), ["Alpha"])
        var titles = IncrementalSearch.albums
        XCTAssertEqual(titles.filter(albums, query: "tw").map(\.title), ["Two"])
    }
}
