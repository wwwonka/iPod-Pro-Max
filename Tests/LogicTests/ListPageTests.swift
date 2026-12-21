import XCTest
@testable import AppLogic

@MainActor
final class ListPageTests: XCTestCase {
    private let model = AppModel()
    private var library: TestLibrary!
    private var ids: [String] = []

    override func setUp() async throws {
        library = try TestLibrary(in: model)
        ids = try library.open(["One", "Two", "Three"]).map { $0.id.uuidString }
    }

    override func tearDown() async throws {
        defer { library.remove() }
        _ = try await library.saved()
    }

    private func list(_ page: SidebarItem) throws -> ListPage {
        model.navigation.go(to: page)
        return try XCTUnwrap(model.shown.listPage)
    }

    func testChromeFollowsNavigationAndFilteredSelection() throws {
        var changes = 0
        let token = model.didChange.observe { changes += 1 }
        defer { token.cancel() }
        try list(.music).select([ids[1], ids[0]])
        XCTAssertEqual(model.shown.playbackSelection?.track.title, "One")
        let before = changes
        model.navigation.search = " Two "
        XCTAssertEqual(changes, before + 1)
        XCTAssertEqual(model.shown.playbackSelection?.rows.map(\.title), ["Two"])
        model.navigation.search = "Three"
        XCTAssertNil(model.shown.playbackSelection)
        model.navigation.show(.device("test"))
        XCTAssertFalse(model.shown.sidebarAvailable)
        XCTAssertNil(model.shown.visibleRows)
        model.navigation.go(to: .artists)
        XCTAssertTrue(model.shown.sidebarAvailable)
        XCTAssertNil(model.shown.playbackSelection)
    }

    func testListActionsAndSortScopes() throws {
        let songs = try list(.music)
        XCTAssertNotNil(songs.toggleFavorite)
        XCTAssertNil(songs.reorder)
        XCTAssertFalse(model.devices.selection.isConnected)
        for kind in [songs.kind, .recentMusic, .favorites] {
            XCTAssertTrue(kind.supportsSyncSelection)
        }
        XCTAssertEqual(try list(.recentMusic).sortScope, "recent")
        for (page, kind) in [(SidebarItem.movies, TrackListKind.videos), (.videoPlaylist("v"), .tvShows),
                              (.podcasts, .podcasts), (.recentPodcasts, .recentPodcasts), (.audiobooks, .audiobooks)] {
            let other = try list(page)
            XCTAssertEqual(other.kind, kind)
            XCTAssertEqual(other.sortScope, "")
            XCTAssertNil(other.reorder)
            XCTAssertNil(other.toggleFavorite)
            XCTAssertFalse(other.kind.supportsSyncSelection)
            XCTAssertNil(other.collection)
            other.select(ids)
            songs.select(ids)
            XCTAssertTrue(model.navigation.selectedSongs.isEmpty)
        }
    }

    func testPlaylistCommandsTargetThePresentedCollection() async throws {
        let id = model.session.createPlaylist(base: "Mix")
        let songs = try list(.music)
        songs.add(ids, id)
        try await model.session.flush()
        let playlist = try list(.playlist(id))
        XCTAssertEqual(playlist.collection?.id, id)
        XCTAssertEqual(playlist.kind, .playlist)
        XCTAssertTrue(playlist.pane.tableActive)
        XCTAssertFalse(playlist.standardTableActive)
        XCTAssertNotNil(playlist.toggleFavorite)
        playlist.select([ids[1]])
        XCTAssertEqual(model.navigation.selectedSongs, [ids[1]])
        try XCTUnwrap(playlist.reorder)([ids[2]], 0)
        playlist.remove([ids[1]], id)
        try await model.session.flush()
        XCTAssertEqual(model.shown.visibleRows?.map(\.id), [ids[2], ids[0]])
    }

    func testOverlaysSuspendTheStandardList() throws {
        let recent = try list(.recentMusic)
        XCTAssertTrue(recent.standardTableActive)
        for page in [SidebarItem.artists, .albums, .photos, .allPlaylists, .device("test")] {
            XCTAssertFalse(try list(page).standardTableActive)
        }
        let back = try list(.recentMusic)
        XCTAssertEqual(back.viewKey, recent.viewKey)
        XCTAssertEqual(back.sortScope, recent.sortScope)
        XCTAssertTrue(back.standardTableActive)
    }

    func testSelectionFollowsFilteredSortedRowsAfterPlaylistCover() throws {
        let songs = try list(.music)
        let selection = [ids[0], ids[1]]
        songs.select(selection)
        let id = model.session.createPlaylist(base: "Cover")
        XCTAssertFalse(try list(.playlist(id)).standardTableActive)
        model.navigation.search = "Two"
        let resumed = try list(.music)
        XCTAssertEqual(resumed.viewKey, songs.viewKey)
        XCTAssertNil(model.shown.playbackSelection)

        var sort = TrackListSort()
        sort.clickHeader(2, inPlaylist: false)
        let rows = try XCTUnwrap(model.shown.visibleRows)
        let sorted = sort.sorted(rows, kind: .text, text: \.title)
        let indices = TrackListSort.reselect(Set(selection), in: sorted, id: \.id)
        resumed.select(indices.map { sorted[$0].id })
        XCTAssertEqual(model.navigation.selectedSongs, [ids[1]])
        XCTAssertEqual(model.shown.playbackSelection?.track.title, "Two")
    }

    func testColumnOrderVisibilityAndSortKeys() {
        XCTAssertEqual(trackColumns.map(\.id), ["sync", "number", "title", "artist", "album", "year", "time", "dateAdded",
                                                "albumArtist", "genre", "composer", "discNumber", "rating",
                                                "comment", "grouping", "bpm", "bitrate", "size", "kind", "dateModified",
                                                "status", "favorite"])
        let hidden = TrackListKind.allSongs.defaultHiddenColumns.union(["title"])
        XCTAssertEqual(trackColumns.filter { $0.isVisible(hidden: hidden, favorites: true, sync: true) }.map(\.id),
                       ["sync", "title", "artist", "album", "year", "time", "favorite"])
        XCTAssertEqual(trackColumns.filter { $0.sortKind == nil }.map(\.id), ["sync", "status", "favorite"])
        XCTAssertEqual(trackColumns[6].sortKind, .duration)
        XCTAssertEqual(trackColumns[7].sortKind, .date)
        XCTAssertEqual(trackColumns.filter(\.optional).map(\.sortKind),
                       [.text, .text, .text, .number, .number, .text, .text, .number, .number, .number, .text, .date])
        XCTAssertEqual(trackColumns[1].menuTitle, "Track Number")
    }
}
