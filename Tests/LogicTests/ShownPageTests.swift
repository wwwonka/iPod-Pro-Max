import LibraryKit
import XCTest
@testable import AppLogic

/// The main window's pages and menus, asked of a whole app with a throwaway library.
@MainActor
final class ShownPageTests: XCTestCase {
    private let model = AppModel()
    private var library: TestLibrary!
    private var songs: [LibraryTrack] = []
    private var ids: [String] { songs.map(\.id.uuidString) }

    override func setUp() async throws {
        library = try TestLibrary(in: model)
        songs = try library.open(["A", "B", "C"])
    }
    override func tearDown() async throws {
        _ = try await library.saved()
        library.remove()
    }

    private func go(_ page: SidebarItem) -> PageTitle? { model.navigation.go(to: page); return model.shown.title }
    private func playlist(_ name: String, _ songs: [String] = []) -> String {
        let id = model.session.createPlaylist(base: name)
        if !songs.isEmpty { model.session.addTracks(songs, toPlaylist: id) }
        return id
    }

    // MARK: Pages

    func testEachPageSaysWhatItHolds() async throws {
        model.session.setFavorite(true, ids: [ids[0]])
        _ = try await library.saved()
        XCTAssertEqual(go(.favorites)?.subtitle, "1 song")
        XCTAssertEqual(go(.artists)?.subtitle, "1 artists")
        XCTAssertEqual(go(.movies).map { [$0.title, $0.subtitle] }, ["Movies", "0 videos"])
        XCTAssertEqual(go(.podcasts).map { [$0.title, $0.subtitle] }, ["Podcasts", ""])
        XCTAssertEqual(go(.photos)?.title, "Photos")

        XCTAssertEqual(go(.albums).map { [$0.title, $0.subtitle] }, ["Albums", "1 albums"])
        model.navigation.open(album: try XCTUnwrap(model.shown.albums.first).id)
        XCTAssertEqual(model.shown.title.map { [$0.title, $0.subtitle] }, ["Album", "Björk · 3 songs"])
        XCTAssertEqual(model.shown.openAlbum?.rows.count, 3)
    }

    func testListFilterKeepsIdentityAndPlaybackRows() async throws {
        let nav = model.navigation
        nav.go(to: .music)
        let key = model.shown.tableViewKey
        model.session.setFavorite(true, ids: [ids[1]])
        _ = try await library.saved()
        nav.filterFavoritesOnly(true, in: nav.sectionScope)
        nav.filter("pop", in: nav.sectionScope)
        let rows = try XCTUnwrap(model.shown.visibleRows)
        XCTAssertEqual(rows.map(\.title), ["B"])
        XCTAssertTrue(rows.sameStorage(as: try XCTUnwrap(model.shown.visibleRows)))
        nav.select(songs: ids)
        XCTAssertEqual(model.shown.playbackSelection?.rows, rows)
        XCTAssertEqual(model.shown.trackCounter(rows.count), "1 song")
        nav.filter("missing", in: nav.sectionScope)
        XCTAssertEqual(model.shown.visibleRows, [])
        XCTAssertEqual(model.shown.filteredListEmptyState?.title, "No Results")
        XCTAssertEqual(model.shown.trackCounter(0), "No items")
        XCTAssertEqual(model.shown.tableViewKey, key)
    }

    func testTheSearchNarrowsTheTable() {
        model.navigation.go(to: .music)
        XCTAssertEqual(model.shown.rows(matching: " bjork ")?.map(\.title), ["A", "B", "C"])
        XCTAssertEqual(model.shown.rows(matching: "nothing")?.count, 0)
        model.navigation.go(to: .artists)
        XCTAssertNil(model.shown.rows(matching: ""), "Artists has no table of its own")
    }

    func testAlbumsGridToAlbumPageAndBackKeepsToolbarRowsAndTableConsistent() throws {
        model.navigation.go(to: .albums)
        XCTAssertEqual(model.shown.layout, .grid(.albums))
        XCTAssertEqual(model.shown.toolbarActions, [.addMusic, .refreshLibrary, .albumFilter])
        XCTAssertTrue(model.shown.showsAlbumGrid)
        XCTAssertNil(model.shown.openAlbum)
        XCTAssertNil(model.shown.rows(matching: ""))
        XCTAssertEqual(model.shown.pane?.tableActive, false)
        XCTAssertNil(model.shown.pane?.cover)

        let album = try XCTUnwrap(model.shown.albums.first)
        model.navigation.open(album: album.id)
        XCTAssertEqual(model.shown.toolbarActions, [.addMusic, .refreshLibrary, .backToAll(title: "All Albums")])
        XCTAssertFalse(model.shown.showsAlbumGrid)
        XCTAssertEqual(model.shown.openAlbum?.id, album.id)
        XCTAssertEqual(model.shown.rows(matching: "")?.map(\.title), ["A", "B", "C"])
        XCTAssertEqual(model.shown.pane?.tableActive, true)
        XCTAssertNil(model.shown.pane?.cover)

        model.navigation.closeDetail()
        XCTAssertEqual(model.shown.toolbarActions, [.addMusic, .refreshLibrary, .albumFilter])
        XCTAssertTrue(model.shown.showsAlbumGrid)
        XCTAssertNil(model.shown.openAlbum)
        XCTAssertNil(model.shown.rows(matching: ""))
        XCTAssertEqual(model.shown.pane?.tableActive, false)
        XCTAssertNil(model.shown.pane?.cover)

        model.navigation.open(album: "missing-album")
        XCTAssertEqual(model.shown.toolbarActions, [.addMusic, .refreshLibrary, .albumFilter])
        XCTAssertTrue(model.shown.showsAlbumGrid)
        XCTAssertEqual(model.shown.pane?.tableActive, false)
    }

    func testArtistsSelectionClearsCoverWhileKeepingTableAsleep() {
        model.navigation.go(to: .artists)
        XCTAssertNotNil(model.shown.artists)
        XCTAssertNil(model.shown.pane?.cover)
        XCTAssertEqual(model.shown.pane?.tableActive, false)

        model.navigation.selectedGroups = []
        XCTAssertNil(model.shown.artists)
        XCTAssertEqual(model.shown.pane?.cover?.title, "Select an Artist")
        XCTAssertEqual(model.shown.pane?.tableActive, false)
    }

    func testGridActivationKeepsPlaylistNavigationSeparateFromAlbumPages() {
        let id = playlist("Road trip")
        model.navigation.go(to: .allPlaylists)
        let select = model.navigation.open(gridPlaylist:)
        var albumPages = 0
        let cell = "playlist:" + id
        PageLayout.GridKind.albums.activate(cell, onSelect: select) { albumPages += 1 }
        PageLayout.GridKind.games.activate(cell, onSelect: select) { albumPages += 1 }
        PageLayout.GridKind.playlists.activate("playlist:missing", onSelect: select) { albumPages += 1 }
        XCTAssertEqual(model.navigation.page, .allPlaylists)
        PageLayout.GridKind.playlists.activate(cell, onSelect: select) { albumPages += 1 }
        XCTAssertEqual(model.navigation.page, .playlist(id))
        XCTAssertEqual(albumPages, 1)
        XCTAssertNil(model.navigation.album)
        XCTAssertNil(model.navigation.playlistFolder)
    }

    func testEmptyAlbumsGridKeepsLibraryGuidanceDuringSearch() throws {
        let empty = AppModel()
        let fixture = try TestLibrary(in: empty)
        defer { fixture.remove() }
        try fixture.open([])
        empty.navigation.go(to: .albums)
        let grid = empty.shown.musicGrid(matching: "missing")
        XCTAssertTrue(grid.items.isEmpty)
        XCTAssertEqual(grid.cover?.title, "No Albums Yet")
    }

    func testMusicGridSearchUsesVisibleItemsAndClearsItsCover() {
        model.navigation.go(to: .albums)
        XCTAssertEqual(model.shown.musicGrid(matching: " bjork ").items.count, 1)
        let missing = model.shown.musicGrid(matching: " missing ")
        XCTAssertTrue(missing.items.isEmpty)
        XCTAssertEqual(missing.cover?.message, "No albums match “missing”.")
        XCTAssertNil(model.shown.musicGrid(matching: "  ").cover)
        XCTAssertEqual(model.shown.pane?.tableActive, false)
    }

    func testEmptyPlaylistGridFolderAndPlaylistTakePrecedenceOverSearch() throws {
        model.navigation.go(to: .allPlaylists)
        XCTAssertEqual(model.shown.musicGrid(matching: "missing").cover?.title, "No Playlists Yet")
        let folder = model.session.createPlaylist(base: "Folder", isFolder: true)
        let empty = playlist("Empty")
        XCTAssertEqual(model.shown.musicGrid(matching: "missing").cover?.title, "No Results")
        let match = model.shown.musicGrid(matching: "Folder")
        XCTAssertNil(match.cover)
        model.navigation.open(gridPlaylist: try XCTUnwrap(match.items.first).id)
        XCTAssertEqual(model.navigation.playlistFolder, folder)
        XCTAssertEqual(model.shown.musicGrid(matching: "missing").cover, PlaylistKind.folder.emptyState)
        model.navigation.closeDetail()
        model.navigation.open(gridPlaylist: try XCTUnwrap(model.shown.musicGrid(matching: "Empty").items.first).id)
        XCTAssertEqual(model.navigation.page, .playlist(empty))
        XCTAssertNil(model.navigation.album)
        XCTAssertEqual(model.shown.pane?.cover, PlaylistKind.standard.emptyState)
    }

    func testTheGridOfPlaylistsSortsAndKeepsItsStorageUntilSomethingChanges() async throws {
        let zulu = playlist("Zulu", [ids[0]])
        _ = playlist("Alpha", [ids[1], ids[2]])
        _ = try await library.saved()
        model.navigation.go(to: .allPlaylists)
        let first = model.shown.musicGrid(matching: "").items
        XCTAssertEqual(first.map(\.title), ["Zulu", "Alpha"])
        XCTAssertTrue(model.shown.musicGrid(matching: "").items.sameStorage(as: first))
        XCTAssertTrue(model.shown.playlists.sameStorage(as: model.shown.playlists))

        var options = model.albumBrowser.options(for: .playlists)
        options.primary = .title
        model.albumBrowser.set(options, for: .playlists)
        let sorted = model.shown.musicGrid(matching: "").items
        XCTAssertEqual(sorted.map(\.title), ["Alpha", "Zulu"])
        XCTAssertTrue(model.shown.musicGrid(matching: "").items.sameStorage(as: sorted))
        XCTAssertEqual(model.albumBrowser.options, AlbumBrowserOptions(), "Albums keeps its own sort")
        XCTAssertEqual(model.shown.musicGrid(matching: "zu").items.map(\.title), ["Zulu"])

        model.session.addTracks([ids[1]], toPlaylist: zulu)
        _ = try await library.saved()
        XCTAssertEqual(model.shown.musicGrid(matching: "").items.last?.rows.count, 2)
    }

    /// Like Albums: asking again hands back the same array, and only a real change makes another one.
    func testTheGridOfPlaylistsIsCachedUntilWhatItComesFromChanges() async throws {
        let id = playlist("Zulu", [ids[0]])
        _ = try await library.saved()
        model.navigation.go(to: .allPlaylists)
        let first = model.shown.musicGrid(matching: "").items
        model.session.library = model.session.library
        XCTAssertTrue(model.shown.musicGrid(matching: "").items.sameStorage(as: first), "same cells, same array")
        model.session.addTracks([ids[1]], toPlaylist: id)
        _ = try await library.saved()
        XCTAssertEqual(model.shown.musicGrid(matching: "").items.first?.rows.count, 2)
    }

    func testTheGridOfPlaylistsOpensFoldersAndPages() throws {
        let folder = model.session.createPlaylist(base: "Folder", isFolder: true), inside = playlist("Inside", [ids[1]])
        model.session.movePlaylist(inside, toFolder: folder, atIndex: nil)
        model.navigation.go(to: .allPlaylists)
        let cell = try XCTUnwrap(model.shown.playlists.first)
        XCTAssertEqual(model.shown.playlists.map(\.title), ["Folder"])
        XCTAssertEqual(cell.artist, "Playlist Folder")
        XCTAssertEqual(model.shown.toolbarActions, [])

        model.navigation.open(gridPlaylist: cell.id)
        XCTAssertEqual(model.navigation.page, .allPlaylists)
        XCTAssertEqual(model.shown.playlists.map(\.title), ["Inside"])
        XCTAssertEqual(model.shown.toolbarActions, [.backToAll(title: "All Playlists")])

        model.navigation.closeDetail()
        XCTAssertEqual(model.shown.playlists.map(\.title), ["Folder"])
        XCTAssertEqual(model.shown.toolbarActions, [])

        model.navigation.open(gridPlaylist: cell.id)
        model.navigation.open(gridPlaylist: try XCTUnwrap(model.shown.playlists.first).id)
        XCTAssertEqual(model.navigation.page, .playlist(inside))
    }

    func testAPlaylistOpenedFromItsTileReturnsToTheGridAsItWas() async throws {
        let folder = model.session.createPlaylist(base: "Folder", isFolder: true)
        let inside = playlist("Inside", [ids[1]]), other = playlist("Other", [ids[0]])
        for id in [inside, other] { model.session.movePlaylist(id, toFolder: folder, atIndex: nil) }
        _ = try await library.saved()
        let nav = model.navigation
        nav.go(to: .allPlaylists)
        nav.open(gridPlaylist: folder)
        nav.filter("i", in: nav.pageScope)
        nav.search = "inside"
        let items = model.shown.musicGrid(matching: nav.search).items
        XCTAssertEqual(items.map(\.title), ["Inside"])
        let filter = nav.sectionFilter

        var signals = 0
        let watching = nav.didChange.observe { signals += 1 }
        nav.open(gridPlaylist: try XCTUnwrap(items.first).id)
        XCTAssertEqual(signals, 1, "no page drawn halfway, with the grid's search")
        XCTAssertEqual(nav.page, .playlist(inside))
        XCTAssertEqual(model.shown.layout, .collection)
        XCTAssertEqual(model.shown.gridLayout, .grid(.playlists))
        XCTAssertEqual(nav.search, "")
        XCTAssertEqual(model.shown.visibleRows?.count, 1)
        XCTAssertTrue(model.shown.musicGrid(matching: nav.search).items.sameStorage(as: items), "the grid behind doesn't reload")
        nav.filter("song", in: nav.pageScope)
        nav.search = "elsewhere"
        XCTAssertTrue(model.shown.musicGrid(matching: nav.search).items.sameStorage(as: items))

        nav.closeDetail()
        XCTAssertNil(nav.gridDetail)
        XCTAssertEqual(nav.page, .allPlaylists)
        XCTAssertEqual(nav.playlistFolder, folder)
        XCTAssertEqual(nav.search, "inside")
        XCTAssertEqual(nav.sectionFilter, filter)
        XCTAssertTrue(model.shown.musicGrid(matching: nav.search).items.sameStorage(as: items))
        withExtendedLifetime(watching) {}
    }

    func testAPlaylistReachedAnyOtherWayHasNoGridBehind() {
        let one = playlist("One", [ids[0]]), two = playlist("Two", [ids[1]])
        let nav = model.navigation
        nav.go(to: .playlist(one))
        XCTAssertNil(nav.gridDetail)
        XCTAssertEqual(model.shown.gridLayout, .collection)
        nav.go(to: .allPlaylists)
        nav.open(gridPlaylist: one)
        XCTAssertNotNil(nav.gridDetail)
        nav.show(.device("iPod"))
        XCTAssertNil(nav.gridDetail, "the iPod's page isn't over the grid")
        nav.show(.playlist(one))
        XCTAssertNotNil(nav.gridDetail)
        nav.go(to: .playlist(two))
        XCTAssertNil(nav.gridDetail)
        nav.go(to: .allPlaylists)
        nav.open(gridPlaylist: one)
        nav.go(to: .allPlaylists)
        XCTAssertNil(nav.gridDetail)
        XCTAssertEqual(nav.page, .allPlaylists)
    }

    func testBackFromAPlaylistWhoseFolderIsGoneShowsTheTopLevel() {
        let folder = model.session.createPlaylist(base: "Folder", isFolder: true), inside = playlist("Inside", [ids[1]])
        model.session.movePlaylist(inside, toFolder: folder, atIndex: nil)
        let nav = model.navigation
        nav.go(to: .allPlaylists)
        nav.open(gridPlaylist: folder)
        nav.open(gridPlaylist: inside)
        model.session.movePlaylist(inside, toFolder: nil, atIndex: nil)
        model.session.deletePlaylist(folder)
        nav.closeDetail()
        XCTAssertNil(nav.playlistFolder)
        XCTAssertEqual(nav.page, .allPlaylists)
    }

    func testPodcastAddPanelAndVideoPageDecisionsAreUnified() {
        model.navigation.go(to: .podcasts)
        XCTAssertEqual(model.shown.toolbarActions, [.addPodcast, .refreshPodcasts])
        XCTAssertFalse(model.shown.showsPodcastAddPanel)

        model.navigation.isAddingPodcast = true
        XCTAssertTrue(model.shown.showsPodcastAddPanel)
        XCTAssertEqual(model.shown.pane?.tableActive, false)
        XCTAssertNil(model.shown.pane?.rows)
        XCTAssertNil(model.shown.pane?.cover)

        model.navigation.go(to: .music)
        XCTAssertFalse(model.shown.showsPodcastAddPanel)
        XCTAssertFalse(model.shown.usesVideoPlaylists)
        XCTAssertEqual(model.shown.tableViewKey, "music")

        model.navigation.go(to: .movies)
        XCTAssertTrue(model.shown.usesVideoPlaylists)
        XCTAssertEqual(model.shown.tableViewKey, "movies")
        XCTAssertEqual(model.shown.toolbarActions, [])
        XCTAssertNil(model.shown.currentPlaylistID)

        model.navigation.go(to: .videoPlaylist("v1"))
        XCTAssertTrue(model.shown.usesVideoPlaylists)
        XCTAssertEqual(model.shown.tableViewKey, "\(SidebarItem.videoPlaylist("v1"))")
        XCTAssertEqual(model.shown.toolbarActions, [.renameVideoPlaylist("v1"), .deleteVideoPlaylist("v1")])
        XCTAssertEqual(model.shown.currentPlaylistID, "v1")
    }

    // MARK: The songs picked

    func testMenusActOnTheListThatHasTheKeyboard() throws {
        model.navigation.go(to: .music)
        XCTAssertFalse(model.selected.canPlay)
        model.navigation.select(songs: [ids[2]])
        XCTAssertEqual(model.selected.rows.map(\.title), ["C"])
        let focused = try XCTUnwrap(model.session.library?.allRows.first { $0.title == "A" })
        model.selected.focused = { [focused] }
        XCTAssertEqual(model.selected.rows.map(\.title), ["A"])
        XCTAssertEqual(model.selected.files.map(\.lastPathComponent), ["A.txt"])
    }

    func testFavoriteTurnsOffOnlyWhenEverySongIsOne() {
        model.session.setFavorite(true, ids: [ids[0]])
        model.navigation.select(songs: ids)
        XCTAssertFalse(model.selected.areFavorites)
        model.selected.toggleFavorite()
        XCTAssertTrue(model.selected.areFavorites)
        model.selected.toggleFavorite()
        XCTAssertFalse(model.selected.areFavorites)
    }

    // MARK: Playlists

    func testAlbumOverlaySharesSectionStateAndKeepsGridFilter() throws {
        let nav = model.navigation
        nav.go(to: .albums)
        nav.filter("grid", in: nav.pageScope)
        let detail = model.shown.makeAlbumDetail()
        let album = try XCTUnwrap(model.shown.albums.first)
        let scope = SectionScope.album(album.id)
        _ = detail.show(album)
        detail.filter("pop")
        detail.choose(.collection(.title))
        detail.choose(.descending)
        XCTAssertEqual(nav.sectionFilter.text(in: scope), "pop")
        XCTAssertEqual(detail.show(album).album.rows.map(\.title), ["C", "B", "A"])
        detail.filter("missing")
        XCTAssertTrue(detail.show(album).album.rows.isEmpty)
        XCTAssertTrue(detail.revealHiddenTrack(ids[1]))
        XCTAssertEqual(nav.sectionFilter.collection(in: scope).key, .title)
        // Going back to the page clears the filters first; the page still has to redraw.
        detail.filter("missing")
        nav.go(backTo: nav.place, selecting: ids[1])
        XCTAssertEqual(nav.sectionFilter.text(in: scope), "")
        XCTAssertTrue(detail.revealHiddenTrack(ids[1]))
        XCTAssertFalse(detail.revealHiddenTrack("elsewhere"))
        nav.filter("grid", in: nav.pageScope)
        detail.close()
        XCTAssertEqual(nav.sectionFilter.collection(in: scope), CollectionOptions())
        XCTAssertEqual(nav.sectionFilter.text(in: nav.pageScope), "grid")
    }

    func testPlaylistCoverAndFolderCacheUseOriginalRows() throws {
        var indexed = try XCTUnwrap(model.session.library)
        var rows = indexed.allRows
        rows[0].artworkKey = "first"
        rows[2].artworkKey = "last"
        let folder = PlaylistInfo(id: "folder", name: "Folder", trackIDs: [], isFolder: true)
        let mix = PlaylistInfo(id: "mix", name: "Mix", trackIDs: ids, parentID: folder.id)
        indexed.playlists = [folder, mix]
        indexed.rowsByPlaylist[mix.id] = rows
        model.session.library = indexed
        let nav = model.navigation
        nav.go(to: .playlist(mix.id))
        nav.chooseCollection(.collection(.title), in: nav.sectionScope)
        nav.chooseCollection(.descending, in: nav.sectionScope)
        XCTAssertEqual(model.shown.visibleRows?.first?.artworkKey, "last")
        XCTAssertEqual(model.shown.playlistCover(mix)?.lastPathComponent, "first.jpg")
        nav.filter("missing", in: nav.sectionScope)
        XCTAssertEqual(model.shown.visibleRows, [])
        XCTAssertEqual(model.shown.playlistCover(mix)?.lastPathComponent, "first.jpg")
        nav.go(to: .playlist(folder.id))
        XCTAssertNil(model.shown.playlistCover(folder))
        let first = try XCTUnwrap(model.shown.visibleRows)
        XCTAssertEqual(first.map(\.number), ["1", "2", "3"])
        XCTAssertTrue(first.sameStorage(as: try XCTUnwrap(model.shown.visibleRows)))
        indexed.rowsByPlaylist[mix.id] = [rows[2]]
        model.session.library = indexed
        XCTAssertEqual(model.shown.visibleRows?.map(\.title), ["C"])
        XCTAssertEqual(model.shown.playlistCover(mix)?.lastPathComponent, "last.jpg")
    }

    func testPlaylistOrderAndDelayedDragUnderFilters() async throws {
        let id = playlist("Mix", ids)
        _ = try await library.saved()
        let nav = model.navigation
        nav.go(to: .playlist(id))
        let scope = nav.sectionScope
        let drag = try XCTUnwrap(model.shown.listPage?.reorder)
        nav.filter("pop", in: scope)
        XCTAssertNil(model.shown.listPage?.reorder)
        drag([ids[2]], 0)
        model.session.reorderTracks([ids[2]], to: 0, inPlaylist: id)
        nav.filter("", in: scope)
        nav.search = "A"
        XCTAssertNil(model.shown.listPage?.reorder)
        drag([ids[2]], 0)
        nav.search = ""
        nav.chooseCollection(.onlyFavorites, in: scope)
        XCTAssertNil(model.shown.listPage?.reorder)
        XCTAssertEqual(model.shown.visibleRows, [])
        nav.chooseCollection(.showAll, in: scope)
        nav.chooseCollection(.collection(.title), in: scope)
        nav.chooseCollection(.descending, in: scope)
        XCTAssertNil(model.shown.listPage?.reorder)
        drag([ids[2]], 0)
        _ = try await library.saved()
        XCTAssertEqual(model.shown.visibleRows?.map(\.title), ["C", "B", "A"])
        nav.chooseCollection(.collection(.order), in: scope)
        XCTAssertNotNil(model.shown.listPage?.reorder)
        XCTAssertEqual(model.shown.visibleRows?.map(\.title), ["A", "B", "C"])
    }

    func testANewPlaylistOpensAndWaitsForItsName() {
        model.playlists.create(isFolder: false)
        let id = model.navigation.playlistID
        XCTAssertNotNil(id)
        XCTAssertEqual(model.playlists.naming, id)
        XCTAssertEqual(model.shown.title.map { [$0.title, $0.subtitle] }, ["New Playlist", "0 songs"])
        model.playlists.stopNaming()
        XCTAssertNil(model.playlists.naming)
    }

    func testDeletingAPlaylistAsksFirst() {
        let id = playlist("Mix")
        var asked: [Question] = []
        model.navigation.go(to: .playlist(id))
        model.playlists.confirm = { asked.append($0); return false }
        model.playlists.delete(id)
        XCTAssertEqual(asked.first?.detail, "Delete “Mix”? Your music files won't be deleted.")
        XCTAssertEqual(model.navigation.page, .playlist(id))
        model.playlists.confirm = { _ in true }
        model.playlists.delete(id)
        XCTAssertEqual(model.navigation.page, .music)
        XCTAssertEqual(model.session.library?.playlists.isEmpty, true)
    }

    func testVideoPlaylistsAreNamedInADialog() async throws {
        var asked: [NameQuestion] = []
        model.playlists.askName = { asked.append($0); return $0.value.isEmpty ? " Clips " : "Films" }
        model.playlists.createVideoPlaylist()
        _ = try await library.saved()
        let id = try XCTUnwrap(model.session.library?.videoPlaylists.first).id
        XCTAssertEqual(model.session.library?.videoPlaylists.map(\.name), ["Clips"])
        model.playlists.renameVideoPlaylist(id)
        let saved = try await library.saved()
        XCTAssertEqual(saved.videoPlaylists.map(\.name), ["Films"])
        XCTAssertEqual(asked.map(\.value), ["", "Clips"])
    }

    // MARK: Messages

    func testMessagesShowOnThePlayer() async {
        model.say("Hello")
        for _ in 0..<20 where model.activity.list.selected == nil { await Task.yield() }
        XCTAssertEqual(model.activity.list.selected?.title, "Hello")
    }

    // MARK: Album Browser Options

    func testMusicGridFavoritesOnlyEmptyStateAndSearchInteraction() async throws {
        model.navigation.go(to: .albums)
        model.albumBrowser.set(AlbumBrowserOptions(favoritesOnly: true))
        let none = model.shown.musicGrid(matching: "")
        XCTAssertTrue(none.items.isEmpty)
        XCTAssertEqual(none.cover?.title, "No Favorite Albums")

        model.session.setFavorite(true, ids: [ids[0]])
        _ = try await library.saved()
        let favOnly = model.shown.musicGrid(matching: "")
        XCTAssertEqual(favOnly.items.count, 1)
        XCTAssertNil(favOnly.cover)

        let noMatch = model.shown.musicGrid(matching: "zzz")
        XCTAssertTrue(noMatch.items.isEmpty)
        XCTAssertEqual(noMatch.cover?.title, "No Results")
    }

    func testMusicGridSortsAlbumsAndPreservesAlbumRating() throws {
        let ratedModel = AppModel()
        let fixture = try TestLibrary(in: ratedModel)
        defer { fixture.remove() }
        let t1 = LibraryTrack(path: "1.m4a", title: "One", artist: "A", album: "Alpha", year: 2020, fileExtension: "m4a", rating: 2)
        let t2 = LibraryTrack(path: "2.m4a", title: "Two", artist: "A", album: "Alpha", year: 2020, fileExtension: "m4a", rating: 4)
        let t3 = LibraryTrack(path: "3.m4a", title: "Three", artist: "B", album: "Beta", year: 2018, fileExtension: "m4a", rating: 5)
        let cache = PortableLibraryCache(tracks: [t1, t2, t3])
        try fixture.store.register(name: "Test")
        try fixture.store.save(cache)
        fixture.session.install(LoadedPortableLibrary(store: fixture.store, cache: cache, configured: true),
                                indexed: Library.portable(cache, source: ""))
        ratedModel.navigation.go(to: .albums)
        ratedModel.albumBrowser.set(AlbumBrowserOptions(primary: .rating, secondary: .title, direction: .descending))

        let grid = ratedModel.shown.musicGrid(matching: "")
        XCTAssertEqual(grid.items.map(\.title), ["Beta", "Alpha"])
        XCTAssertEqual(grid.items.map(\.rating), [5, 3])
    }
}
