#if os(macOS)
import AppKit
import AppKitBackend
import AppLogic
import LibraryKit
import MacTheme
@_spi(Backends) import SwiftCrossUI
import Testing
@testable import AppUI

private final class FocusableView: NSView { override var acceptsFirstResponder: Bool { true } }

/// The page opened from a tile, an album's or a playlist's, over the grid that stays mounted.
@MainActor
@Suite(.serialized) struct GridDetailPageTests {
    private let window: NSWindow
    private let host: UnderToolbarHost
    private let collection: AlbumCollectionView
    private let coordinator = AlbumBrowser.Coordinator()
    private let rows = (0..<3).map {
        TrackRow(id: "s\($0)", title: "Song \($0)", artist: "Artist", album: "Album", number: "\($0 + 1)",
                 year: "", duration: "3:00", path: "/fixture/\($0).mp3")
    }
    private var items: [AlbumInfo] {
        (0..<80).map { AlbumInfo(id: "playlist:\($0)", title: "Playlist \($0)", year: "", rows: rows, durationMs: 0, artist: "") }
    }

    init() {
        host = AlbumBrowser.makeHost(coordinator: coordinator)
        host.scroll.scrollerStyle = .overlay
        collection = host.scroll.documentView as! AlbumCollectionView
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
        window = NSWindow(contentRect: root.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = root
        host.frame = NSRect(x: 0, y: 0, width: 1000, height: 700 - CGFloat(titleBarHeight))
        root.addSubview(host)
    }

    private func settle() {
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.03))
        window.contentView?.layoutSubtreeIfNeeded()
    }

    private func waitUntilClosed() async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while coordinator.overlay.page != nil && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(coordinator.overlay.page == nil && host.overlay == nil && host.scroll.alphaValue == 1)
    }

    private func grid(_ items: [AlbumInfo], kind: PageLayout.GridKind = .playlists, open id: String? = nil,
                      folder: String = "root", onSelect: @escaping (String) -> Void = { _ in }, onBack: @escaping () -> Void = {}) {
        var browser = AlbumBrowser(albums: items, artworkFolder: nil, query: "", onSelect: onSelect)
        browser.kind = kind
        browser.contentIdentity = kind == .playlists ? folder : nil
        browser.playlistPage = id.map { id in
            PlaylistPage(playlist: PlaylistInfo(id: id, name: "Playlist \(id)", trackIDs: rows.map(\.id)), rows: rows,
                         playlists: [], revision: 0, onPlay: { _, _ in }, onToggleFavorite: { _, _ in },
                         onAddToPlaylist: { _, _ in }, onRemoveFromPlaylist: { _, _ in }, onReorder: nil, onSelection: { _ in },
                         options: CollectionOptions(), onFilter: { _ in }, onChoice: { _ in }, onChangeCover: {}, onRename: { _ in },
                         onBack: onBack)
        }
        browser.update(host, coordinator: coordinator)
        settle()
    }

    /// As the user does, so that a grid just shown no longer pins itself to its top.
    private func userScroll(_ scroll: NSScrollView, to y: CGFloat) {
        scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
        scroll.reflectScrolledClipView(scroll.contentView)
        NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: scroll)
        settle()
    }

    private func tile(_ index: Int) throws -> AlbumTile {
        try #require(collection.item(at: IndexPath(item: index, section: 0)) as? AlbumTile)
    }
    private func firstTileInView() throws -> Int {
        let visible = host.scroll.contentView.bounds.insetBy(dx: 0, dy: 120)
        return try #require(collection.indexPathsForVisibleItems().map(\.item).sorted().first {
            collection.layoutAttributesForItem(at: IndexPath(item: $0, section: 0)).map { visible.contains($0.frame) } == true
        })
    }

    @Test func aPlaylistOpensFromItsTileAndBackRestoresTheGrid() async throws {
        defer { window.close() }
        let items = items
        var opened: String?
        grid(items, onSelect: { opened = $0 })
        userScroll(host.scroll, to: 900)
        let origin = host.scroll.contentView.bounds.origin
        #expect(origin.y == 900)
        let index = try firstTileInView()
        window.makeFirstResponder(collection)
        coordinator.activate(IndexPath(item: index, section: 0), in: collection)
        #expect(opened == items[index].id, "navigation decides")
        #expect(coordinator.overlay.page == nil)

        var backs = 0
        grid(items, open: "\(index)", onBack: { backs += 1 })
        let page = try #require(coordinator.overlay.page)
        #expect(coordinator.overlay.transitioning && page.superview === host)
        #expect(page.album?.id == items[index].id && page.table.playlistMode && page.table.rows.count == 3)
        #expect(!page.backButton.isHidden && !page.backdrop.veil.isHidden)
        #expect(try tile(index).transitionLabels.allSatisfy { $0.alphaValue == 0 } || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        #expect(window.firstResponder === page.songList)
        grid(items, open: "\(index)", onBack: { backs += 1 })
        #expect(coordinator.overlay.page === page, "an update keeps the same page")
        // Songs or covers changed behind the page: the grid reloads without moving.
        var changed = items
        changed[0].title = "Renamed"
        grid(changed, open: "\(index)", onBack: { backs += 1 })
        #expect(host.scroll.contentView.bounds.origin == origin)

        page.backButton.performClick(nil)
        #expect(backs == 1)
        grid(changed)
        #expect(coordinator.overlay.closingPage)
        try await waitUntilClosed()
        #expect(host.scroll.contentView.bounds.origin == origin)
        #expect(window.firstResponder === collection)
        #expect(coordinator.selection.ids.isEmpty && coordinator.selectedIndex == nil)
        #expect(try tile(index).transitionLabels.allSatisfy { $0.alphaValue == 1 })
        #expect(try !tile(index).view.isAccessibilitySelected())
    }

    @Test func aTileOutOfViewOrGoneFadesWithoutMovingTheGrid() async throws {
        defer { window.close() }
        let items = items
        grid(items)
        grid(items, open: "79")
        #expect(coordinator.overlay.page != nil)
        let origin = host.scroll.contentView.bounds.origin
        grid(items)
        try await waitUntilClosed()
        #expect(host.scroll.contentView.bounds.origin == origin, "no jump to the tile")

        grid(items, open: "1")
        let without = items.filter { $0.id != "playlist:1" }
        grid(without, open: "1")
        #expect(coordinator.overlay.page != nil, "navigation alone closes a playlist")
        grid(without)
        try await waitUntilClosed()
    }

    @Test func reopeningWhileThePageFadesOutShowsTheNewPlaylist() throws {
        defer { window.close() }
        let items = items
        grid(items)
        grid(items, open: "1")
        grid(items)
        #expect(coordinator.overlay.closingPage)
        grid(items, open: "2")
        #expect(coordinator.overlay.page?.album?.id == "playlist:2" && !coordinator.overlay.closingPage)
        #expect(host.subviews.filter { $0 is AlbumPageView }.count == 1)
        coordinator.cancelPage(in: collection)
    }

    @Test func anotherGridReplacesThePageAtOnce() throws {
        defer { window.close() }
        let items = items
        grid(items, folder: "folder")
        grid(items, open: "1", folder: "folder")
        grid(Array(items.prefix(5)))
        #expect(coordinator.overlay.page == nil && host.scroll.alphaValue == 1)
        grid(items, open: "1")
        grid(Array(items.prefix(5)), kind: .albums)
        #expect(coordinator.overlay.page == nil && host.scroll.alphaValue == 1)
    }

    @Test func leavingForTheSidebarKeepsItsFocus() async throws {
        defer { window.close() }
        let items = items
        let sidebar = FocusableView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        window.contentView?.addSubview(sidebar)
        grid(items)
        grid(items, open: "1")
        window.makeFirstResponder(sidebar)
        grid(items)
        try await waitUntilClosed()
        #expect(window.firstResponder === sidebar)
    }

    @Test func anAlbumStillOpensAndClosesFromTheGridItself() async throws {
        defer { window.close() }
        let items = items
        grid(items, kind: .albums)
        userScroll(host.scroll, to: 900)
        let origin = host.scroll.contentView.bounds.origin
        let index = try firstTileInView()
        window.makeFirstResponder(collection)
        coordinator.activate(IndexPath(item: index, section: 0), in: collection)
        let page = try #require(coordinator.overlay.page)
        #expect(page.album?.id == items[index].id && !page.table.playlistMode && !page.backButton.isHidden)
        grid(items, kind: .albums)
        #expect(coordinator.overlay.page === page, "no playlist open doesn't close an album")
        page.onCancel()
        try await waitUntilClosed()
        #expect(host.scroll.contentView.bounds.origin == origin)
        #expect(window.firstResponder === collection && coordinator.selection.ids.isEmpty)
    }

    /// The window's content as `ContentView` assembles it, without its launch tasks.
    private struct Detail: View {
        var body: some View { ContentView().detailView(tableRows: AppModel.shared.shown.visibleRows) }
    }

    @Test func theAppKeepsTheGridMountedBehindItsPlaylist() async throws {
        window.close()
        let model = AppModel.shared, nav = model.navigation
        let (library, page) = (model.session.library, nav.page)
        defer { nav.go(to: page); model.session.library = library }
        var fixture = Library(source: "test", allRows: rows, artists: [], rowsByArtist: [:], albumsByArtist: [:],
                              playlists: [], rowsByPlaylist: [:], loadMs: 0, indexMs: 0)
        fixture.playlists = [PlaylistInfo(id: "folder", name: "Folder", trackIDs: [], isFolder: true)]
            + (0..<60).map { PlaylistInfo(id: "p\($0)", name: "Playlist \($0)", trackIDs: rows.map(\.id), parentID: "folder") }
        for playlist in fixture.playlists where !playlist.isFolder { fixture.rowsByPlaylist[playlist.id] = rows }
        model.session.library = fixture
        nav.go(to: .allPlaylists)
        nav.open(gridPlaylist: "folder")

        let size = NSSize(width: 1000, height: 700)
        let window = NSCustomWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let backend = AppKitBackend()
        let environment = backend.computeRootEnvironment(defaultEnvironment: EnvironmentValues(backend: backend))
            .with(\.window, window)
        let node = AnyViewGraphNode(for: Detail(), backend: backend, environment: environment)
        let root: NSView = node.widget.into()
        window.contentView = root
        func draw() async throws {
            _ = node.computeLayout(with: Detail(), proposedSize: ProposedViewSize(1000, 700), environment: environment)
            _ = node.commit()
            root.frame = NSRect(origin: .zero, size: size)
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(40))
        }
        func all<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
            view.subviews.flatMap { ((($0 as? T).map { [$0] }) ?? []) + all(type, in: $0) }
        }
        try await draw()
        let grid = try #require(all(AlbumCollectionView.self, in: root).first)
        let scroll = try #require(grid.enclosingScrollView)
        #expect(grid.coordinator?.albums.count == 60 && all(AlbumPageView.self, in: root).isEmpty)
        userScroll(scroll, to: 500)
        let origin = scroll.contentView.bounds.origin
        #expect(origin.y == 500)

        let coordinator = try #require(grid.coordinator)
        let index = try #require(grid.indexPathsForVisibleItems().map(\.item).sorted().dropFirst(8).first)
        coordinator.activate(IndexPath(item: index, section: 0), in: grid)
        let id = coordinator.albums[index].id
        #expect(nav.gridDetail?.origin.folder == "folder")
        try await draw()
        let pages = all(AlbumPageView.self, in: root)
        #expect(pages.count == 1 && pages.first?.album?.id == id && pages.first?.table.rows.count == 3)
        let visibleBackButtons = all(PageBackButtonMac.self, in: root).filter { !$0.isHidden }
        #expect(visibleBackButtons.count == 1 && pages.first?.backButton.isHidden == true,
                "the title-bar back action replaces the detail's floating button")
        #expect(all(AlbumCollectionView.self, in: root).first === grid, "the same grid, still mounted")
        #expect(scroll.contentView.bounds.origin == origin)

        try #require(visibleBackButtons.first).performClick(nil)
        #expect(nav.page == .allPlaylists && nav.playlistFolder == "folder", "Back returns to the preserved folder grid")
        try await draw()
        let deadline = ContinuousClock.now + .seconds(3)
        while coordinator.overlay.page != nil && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(all(AlbumPageView.self, in: root).isEmpty)
        #expect(all(AlbumCollectionView.self, in: root).first === grid && scroll.contentView.bounds.origin == origin)

        nav.go(to: .playlist("p3"))
        try await draw()
        let direct = all(AlbumPageView.self, in: root)
        #expect(direct.count == 1 && direct.first?.backButton.isHidden == true && all(AlbumCollectionView.self, in: root).isEmpty)
        #expect(all(PageBackButtonMac.self, in: root).filter { !$0.isHidden }.count == 1,
                 "a known previous page has one title-bar Back action")
    }

    @Test func aPlaylistOpenedFromTheSidebarHasNoBackButton() {
        let page = AlbumPageView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        page.configurePlaylist(TrackTable.Coordinator())
        #expect(page.backButton.isHidden && page.backdrop.veil.isHidden && page.backdrop.gridBlur.isHidden)
    }
}
#endif
