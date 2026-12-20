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

    private func makeBackSwipeEvent() throws -> NSEvent {
        let cg = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: 0, wheel2: -1, wheel3: 0))
        let event = try #require(NSEvent(cgEvent: cg))
        #expect(event.deltaX < 0)
        return event
    }

    private func all<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        view.subviews.flatMap { ((($0 as? T).map { [$0] }) ?? []) + all(type, in: $0) }
    }

    private func resetNavigation(_ nav: AppNavigation, to page: SidebarItem) {
        nav.interceptGridBack = nil
        while nav.canGoBack { nav.closeDetail() }
        nav.show(page)
    }

    private func waitUntilBackSettled(_ chrome: MacChrome) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while chrome.player.isAwaitingBackClearance && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(15))
        }
        #expect(!chrome.player.isAwaitingBackClearance)
    }

    /// Live visual frame in `superview` coordinates, accounting for any in-flight `"fullScreenSpacing"` shift.
    private func visualFrame(of view: NSView) -> NSRect {
        guard let layer = view.layer,
              let anim = layer.animation(forKey: "fullScreenSpacing") as? CABasicAnimation else { return view.frame }
        if let presentation = layer.presentation(), abs(presentation.transform.m41) > 0.001 {
            return view.frame.offsetBy(dx: presentation.transform.m41, dy: 0)
        }
        let from = (anim.fromValue as? NSNumber).map { CGFloat($0.doubleValue) } ?? 0
        return view.frame.offsetBy(dx: from, dy: 0)
    }

    @Test func theAppKeepsTheGridMountedBehindItsPlaylist() async throws {
        window.close()
        let model = AppModel.shared, nav = model.navigation
        let (library, savedPage) = (model.session.library, nav.page)
        defer { resetNavigation(nav, to: savedPage); model.session.library = library }
        var fixture = Library(source: "test", allRows: rows, artists: [], rowsByArtist: [:], albumsByArtist: [:],
                              playlists: [], rowsByPlaylist: [:], loadMs: 0, indexMs: 0)
        fixture.playlists = [PlaylistInfo(id: "folder", name: "Folder", trackIDs: [], isFolder: true)]
            + (0..<60).map { PlaylistInfo(id: "p\($0)", name: "Playlist \($0)", trackIDs: rows.map(\.id), parentID: "folder") }
        for playlist in fixture.playlists where !playlist.isFolder { fixture.rowsByPlaylist[playlist.id] = rows }
        model.session.library = fixture
        resetNavigation(nav, to: .allPlaylists)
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
        let chrome = MacChrome.installHeaderForTesting(on: window, model: model)
        func draw() async throws {
            _ = node.computeLayout(with: Detail(), proposedSize: ProposedViewSize(Double(window.frame.width), Double(window.frame.height)), environment: environment)
            _ = node.commit()
            root.frame = NSRect(origin: .zero, size: window.contentView?.bounds.size ?? size)
            chrome.layoutPlayerHeader()
            window.contentView?.superview?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(40))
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
        try await waitUntilBackSettled(chrome)
        let pages = all(AlbumPageView.self, in: root)
        let detailPage = try #require(pages.first)
        #expect(pages.count == 1 && detailPage.album?.id == id && detailPage.table.rows.count == 3)
        let frameRoot = try #require(window.contentView?.superview)
        let visibleBackButtons = all(PageBackButtonMac.self, in: frameRoot).filter { !$0.isHidden }
        #expect(visibleBackButtons.count == 1 && visibleBackButtons.first === chrome.player.backButton,
                "strictly one visible Back chevron, hosted in PlayerHeaderMac")
        #expect(detailPage.backButton.isHidden && detailPage.compactHeader.backButton.isHidden,
                "the header Back chevron replaces both detail back buttons")
        let duplicateTextButtons = all(NSButton.self, in: frameRoot).filter { !$0.isHidden && $0.title.contains("All ") }
        #expect(duplicateTextButtons.isEmpty, "no duplicate .backToAll button remains")

        // Verify hit-testing and non-overlapping geometry after window controls at narrow and standard widths.
        for width in [820.0, 1000.0] {
            var resized = window.frame; resized.size.width = width
            window.setFrame(resized, display: false)
            try await draw()
            let header = try #require(chrome.playerHeader)
            let zoom = try #require(chrome.windowControl(.zoomButton))
            let close = try #require(chrome.windowControl(.closeButton))
            let back = chrome.player.backButton
            #expect(back.superview === header && !back.isHidden)
            #expect(back.frame.minX > zoom.frame.maxX, "Back sits after the traffic-light window controls")
            #expect(back.frame.maxX <= chrome.player.transport.frame.minX, "Back clears player.transport")
            #expect(!back.frame.intersects(chrome.player.transport.frame))
            #expect(!back.frame.intersects(chrome.player.volumeView.frame))
            #expect(!back.frame.intersects(chrome.player.route.frame))
            #expect(!back.frame.intersects(chrome.player.lcd.frame))
            #expect(abs(back.frame.midY - close.frame.midY) <= 0.5)
            let backCenter = back.convert(NSPoint(x: back.bounds.midX, y: back.bounds.midY), to: frameRoot)
            #expect(frameRoot.hitTest(backCenter) === back, "PlayerHeaderMac never intercepts clicks on the Back chevron")
        }

        // Anti-double-close guard: clicking Back twice while the playlist overlay fades out stays in the folder.
        chrome.player.backButton.performClick(nil)
        #expect(coordinator.overlay.closingPage)
        chrome.player.backButton.performClick(nil)
        #expect(nav.page == .allPlaylists && nav.playlistFolder == "folder", "a double Back during fade-out stays in the folder")
        try await draw()
        let deadline = ContinuousClock.now + .seconds(3)
        while coordinator.overlay.page != nil && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(all(AlbumPageView.self, in: root).isEmpty)
        #expect(all(AlbumCollectionView.self, in: root).first === grid && scroll.contentView.bounds.origin == origin)
        withExtendedLifetime(chrome) {}
    }

    @Test func albumOverlayHidesDetailBackAndReturnsToGridRegardlessOfPreviousPage() async throws {
        window.close()
        let model = AppModel.shared, nav = model.navigation
        let (library, savedPage) = (model.session.library, nav.page)
        defer { resetNavigation(nav, to: savedPage); model.session.library = library }
        let albumRows = (0..<24).map {
            TrackRow(id: "a\($0)", title: "Track \($0)", artist: "Artist \($0 / 3)", album: "Album \($0 / 3)",
                     number: "\(($0 % 3) + 1)", year: "2024", duration: "3:00", path: "/fixture/\($0).mp3")
        }
        let albums = (0..<8).map { index in
            AlbumInfo(id: "album-\(index)", title: "Album \(index)", year: "2024",
                      rows: Array(albumRows[(index * 3)..<((index + 1) * 3)]), durationMs: 540_000, artist: "Artist \(index)")
        }
        var fixture = Library(source: "test", allRows: albumRows, artists: [], rowsByArtist: [:], albumsByArtist: [:],
                              playlists: [], rowsByPlaylist: [:], loadMs: 0, indexMs: 0)
        fixture.albums = albums
        model.session.library = fixture

        // Case 1: previousPage == nil (app starts directly on Albums).
        resetNavigation(nav, to: .albums)
        #expect(nav.page == .albums && !nav.canGoBack)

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
        let chrome = MacChrome.installHeaderForTesting(on: window, model: model)
        func draw() async throws {
            _ = node.computeLayout(with: Detail(), proposedSize: ProposedViewSize(1000, 700), environment: environment)
            _ = node.commit()
            root.frame = NSRect(origin: .zero, size: size)
            chrome.layoutPlayerHeader()
            window.contentView?.superview?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(40))
        }
        func waitOverlayClosed(_ coordinator: AlbumBrowser.Coordinator) async throws {
            let deadline = ContinuousClock.now + .seconds(3)
            while coordinator.overlay.page != nil && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(coordinator.overlay.page == nil)
        }

        try await draw()
        #expect(chrome.player.backButton.isHidden)
        let grid = try #require(all(AlbumCollectionView.self, in: root).first)
        let coordinator = try #require(grid.coordinator)

        coordinator.activate(IndexPath(item: 0, section: 0), in: grid)
        try await draw()
        try await waitUntilBackSettled(chrome)
        let firstOverlay = try #require(coordinator.overlay.page)
        let frameRoot = try #require(window.contentView?.superview)
        #expect(nav.gridAlbum == "album-0" && nav.canGoBack)
        #expect(!chrome.player.backButton.isHidden)
        #expect(firstOverlay.backButton.isHidden && firstOverlay.compactHeader.backButton.isHidden,
                "old detail backButton stays hidden even when previousPage == nil")
        #expect(all(PageBackButtonMac.self, in: frameRoot).filter { !$0.isHidden }.count == 1)

        chrome.player.backButton.performClick(nil)
        #expect(nav.gridAlbum == nil && nav.page == .albums && !nav.canGoBack)
        try await draw()
        try await waitOverlayClosed(coordinator)
        #expect(chrome.player.backButton.isHidden)

        // Case 2: previousPage != nil (Songs -> Albums -> Album tile), closed via double AppKit swipe.
        resetNavigation(nav, to: .music)
        nav.go(to: .albums)
        try await draw()
        try await waitUntilBackSettled(chrome)
        #expect(nav.page == .albums && nav.canGoBack && !chrome.player.backButton.isHidden)
        let mountedGrid = try #require(all(AlbumCollectionView.self, in: root).first)
        let mountedCoord = try #require(mountedGrid.coordinator)
        mountedCoord.activate(IndexPath(item: 1, section: 0), in: mountedGrid)
        try await draw()
        let secondOverlay = try #require(mountedCoord.overlay.page)
        #expect(nav.gridAlbum == "album-1" && secondOverlay.backButton.isHidden && secondOverlay.compactHeader.backButton.isHidden)

        let swipeEvent = try makeBackSwipeEvent()
        secondOverlay.table.swipe(with: swipeEvent)
        #expect(mountedCoord.overlay.closingPage)
        #expect(nav.gridAlbum == nil && nav.page == .albums && nav.canGoBack,
                "swiping back closes the album overlay to the Albums grid instead of ejecting to previousPage")
        // Second swipe and header click while still fading out must both be ignored by the double-close guard.
        secondOverlay.table.swipe(with: swipeEvent)
        chrome.player.backButton.performClick(nil)
        #expect(nav.page == .albums && nav.canGoBack, "duplicate swipe/click during fade-out does not pop previousPage")

        try await draw()
        try await waitOverlayClosed(mountedCoord)
        #expect(all(AlbumCollectionView.self, in: root).first === mountedGrid)

        // Once the overlay has finished closing, clicking Back returns to previousPage (.music).
        chrome.player.backButton.performClick(nil)
        #expect(nav.page == .music && !nav.canGoBack)
        withExtendedLifetime(chrome) {}
    }

    @Test func playlistToPlaylistOutsideGridReturnsViaHeaderClickAndAppKitSwipe() async throws {
        window.close()
        let model = AppModel.shared, nav = model.navigation
        let (library, savedPage) = (model.session.library, nav.page)
        defer { resetNavigation(nav, to: savedPage); model.session.library = library }
        let fixture = Library(source: "test", allRows: rows, artists: [], rowsByArtist: [:], albumsByArtist: [:],
                              playlists: [
                                  PlaylistInfo(id: "pl-a", name: "Playlist A", trackIDs: rows.map(\.id)),
                                  PlaylistInfo(id: "pl-b", name: "Playlist B", trackIDs: rows.map(\.id)),
                              ],
                              rowsByPlaylist: ["pl-a": rows, "pl-b": rows], loadMs: 0, indexMs: 0)
        model.session.library = fixture

        resetNavigation(nav, to: .playlist("pl-a"))
        #expect(nav.page == .playlist("pl-a") && !nav.canGoBack)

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
        let chrome = MacChrome.installHeaderForTesting(on: window, model: model)
        func draw() async throws {
            _ = node.computeLayout(with: Detail(), proposedSize: ProposedViewSize(1000, 700), environment: environment)
            _ = node.commit()
            root.frame = NSRect(origin: .zero, size: size)
            chrome.layoutPlayerHeader()
            window.contentView?.superview?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(40))
        }

        try await draw()
        #expect(chrome.player.backButton.isHidden)

        // Playlist A -> Playlist B -> click header Back -> Playlist A
        nav.go(to: .playlist("pl-b"))
        try await draw()
        try await waitUntilBackSettled(chrome)
        let pageB1 = try #require(all(AlbumPageView.self, in: root).first)
        #expect(nav.gridDetail == nil && nav.canGoBack && !chrome.player.backButton.isHidden)
        #expect(pageB1.backButton.isHidden && pageB1.backdrop.veil.isHidden)
        chrome.player.backButton.performClick(nil)
        try await draw()
        #expect(nav.page == .playlist("pl-a") && !nav.canGoBack && chrome.player.backButton.isHidden)

        // Playlist A -> Playlist B -> AppKit two-finger swipe -> Playlist A
        nav.go(to: .playlist("pl-b"))
        try await draw()
        try await waitUntilBackSettled(chrome)
        let pageB2 = try #require(all(AlbumPageView.self, in: root).first)
        #expect(nav.page == .playlist("pl-b") && nav.canGoBack && !chrome.player.backButton.isHidden)
        let swipeEvent = try makeBackSwipeEvent()
        pageB2.table.swipe(with: swipeEvent)
        try await draw()
        #expect(nav.page == .playlist("pl-a") && !nav.canGoBack && chrome.player.backButton.isHidden)
        withExtendedLifetime(chrome) {}
    }

    @Test func backChevronSequencesWithTransportWithoutOverlapInWindowedFullScreenAndReducedMotion() async throws {
        window.close()
        let model = AppModel.shared, nav = model.navigation
        let (library, savedPage) = (model.session.library, nav.page)
        defer { resetNavigation(nav, to: savedPage); model.session.library = library }
        let fixture = Library(source: "test", allRows: rows, artists: [], rowsByArtist: [:], albumsByArtist: [:],
                              playlists: [PlaylistInfo(id: "folder", name: "Folder", trackIDs: [], isFolder: true)],
                              rowsByPlaylist: [:], loadMs: 0, indexMs: 0)
        model.session.library = fixture
        resetNavigation(nav, to: .allPlaylists)

        let size = NSSize(width: 1000, height: 700)
        let window = NSCustomWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let root = NSView(frame: NSRect(origin: .zero, size: size))
        window.contentView = root
        let chrome = MacChrome.installHeaderForTesting(on: window, model: model)
        chrome.player.reducesMotion = { false }
        chrome.layoutPlayerHeader()
        let frameRoot = try #require(window.contentView?.superview)
        frameRoot.layoutSubtreeIfNeeded()

        let back = chrome.player.backButton
        let transport = chrome.player.transport
        let previousButton = try #require(transport.subviews.first)
        let zoom = try #require(chrome.windowControl(.zoomButton))

        // 1. Windowed mode (normal motion): mid-transition holds Back hidden until transport clears x=72..96.
        #expect(back.isHidden && transport.frame.minX == 74)
        nav.open(gridPlaylist: "folder")
        chrome.layoutPlayerHeader()
        frameRoot.layoutSubtreeIfNeeded()
        #expect(chrome.player.showsBackButton && chrome.player.isAwaitingBackClearance)
        #expect(back.isHidden, "chevron must stay hidden while transport is still shifting out of x=74..96")
        #expect(transport.layer?.animation(forKey: "fullScreenSpacing") != nil)
        let midWindowedTransport = visualFrame(of: transport)
        #expect(midWindowedTransport.minX >= 74 - 0.5 && midWindowedTransport.minX < back.frame.maxX)
        let futureBackCenter = back.convert(NSPoint(x: back.bounds.midX, y: back.bounds.midY), to: frameRoot)
        #expect(frameRoot.hitTest(futureBackCenter) !== back, "unrevealed chevron must not steal hitTest mid-shift")
        let prevCenter = previousButton.convert(NSPoint(x: previousButton.bounds.midX, y: previousButton.bounds.midY), to: frameRoot)
        let prevHit = frameRoot.hitTest(prevCenter)
        #expect(prevHit === previousButton || prevHit?.isDescendant(of: previousButton) == true)

        try await Task.sleep(for: .milliseconds(30))
        if chrome.player.isAwaitingBackClearance {
            #expect(back.isHidden, "still hidden partway through transport clearance")
        }

        try await waitUntilBackSettled(chrome)
        #expect(!back.isHidden && transport.layer?.animation(forKey: "fullScreenSpacing") == nil)
        #expect(back.frame.minX == 72 && back.frame.maxX == 96 && transport.frame.minX == 104)
        #expect(back.frame.minX > zoom.frame.maxX && !visualFrame(of: back).intersects(visualFrame(of: transport)))
        let settledBackCenter = back.convert(NSPoint(x: back.bounds.midX, y: back.bounds.midY), to: frameRoot)
        #expect(frameRoot.hitTest(settledBackCenter) === back)

        // Hiding Back removes the chevron immediately before transport glides left into x=74.
        nav.closeDetail()
        chrome.layoutPlayerHeader()
        #expect(back.isHidden && frameRoot.hitTest(settledBackCenter) !== back)

        // 2. Full screen with traffic lights visible (normal motion): x=76..100 vs transport 82 -> 108.
        chrome.player.setFullScreenLayout(true, animated: false)
        chrome.player.setTrafficLightsRevealed(true, animated: false)
        chrome.layoutPlayerHeader()
        frameRoot.layoutSubtreeIfNeeded()
        #expect(chrome.player.fullScreenLayout && chrome.player.trafficLightsRevealed)
        #expect(back.isHidden && transport.frame.minX == 82)

        nav.open(gridPlaylist: "folder")
        chrome.layoutPlayerHeader()
        frameRoot.layoutSubtreeIfNeeded()
        #expect(chrome.player.isAwaitingBackClearance && back.isHidden,
                "in full screen with visible traffic lights, chevron stays hidden while transport shifts out of x=82..100")
        let midFSTransport = visualFrame(of: transport)
        #expect(midFSTransport.minX >= 82 - 0.5 && midFSTransport.minX < back.frame.maxX)
        let fsFutureBackCenter = back.convert(NSPoint(x: back.bounds.midX, y: back.bounds.midY), to: frameRoot)
        #expect(frameRoot.hitTest(fsFutureBackCenter) !== back)

        try await waitUntilBackSettled(chrome)
        #expect(!back.isHidden && transport.layer?.animation(forKey: "fullScreenSpacing") == nil)
        #expect(back.frame.minX == 76 && back.frame.maxX == 100 && transport.frame.minX == 108)
        #expect(back.frame.minX > zoom.frame.maxX)
        #expect(!visualFrame(of: back).intersects(visualFrame(of: transport)))
        #expect(!back.frame.intersects(chrome.player.volumeView.frame))
        #expect(!back.frame.intersects(chrome.player.route.frame))
        let fsBackCenter = back.convert(NSPoint(x: back.bounds.midX, y: back.bounds.midY), to: frameRoot)
        #expect(frameRoot.hitTest(fsBackCenter) === back)

        // Hiding/revealing traffic lights in full screen while Back is already shown shifts both in lockstep without overlap.
        chrome.player.setTrafficLightsRevealed(false, animated: true)
        chrome.layoutPlayerHeader()
        #expect(!back.isHidden && visualFrame(of: transport).minX - visualFrame(of: back).maxX >= 7.5)
        chrome.player.setTrafficLightsRevealed(true, animated: true)
        chrome.layoutPlayerHeader()
        #expect(!back.isHidden && visualFrame(of: transport).minX - visualFrame(of: back).maxX >= 7.5)
        #expect(frameRoot.hitTest(back.convert(NSPoint(x: back.bounds.midX, y: back.bounds.midY), to: frameRoot)) === back)

        // 3. Reduce Motion: immediate non-overlapping placement and hitTest in both full screen (lights visible) and windowed mode.
        nav.closeDetail()
        chrome.player.reducesMotion = { true }
        for fullScreen in [true, false] {
            chrome.player.setFullScreenLayout(fullScreen, animated: false)
            if fullScreen { chrome.player.setTrafficLightsRevealed(true, animated: false) }
            chrome.layoutPlayerHeader()
            nav.open(gridPlaylist: "folder")
            chrome.layoutPlayerHeader()
            frameRoot.layoutSubtreeIfNeeded()
            #expect(!chrome.player.isAwaitingBackClearance && !back.isHidden)
            #expect(transport.layer?.animation(forKey: "fullScreenSpacing") == nil)
            #expect(back.layer?.animation(forKey: "scrollReveal") == nil)
            #expect(back.frame.minX > zoom.frame.maxX && back.frame.maxX + 8 <= transport.frame.minX)
            let center = back.convert(NSPoint(x: back.bounds.midX, y: back.bounds.midY), to: frameRoot)
            #expect(frameRoot.hitTest(center) === back)
            nav.closeDetail()
        }
        withExtendedLifetime(chrome) {}
    }

    @Test func aPlaylistOpenedFromTheSidebarHasNoBackButton() {
        let page = AlbumPageView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        page.configurePlaylist(TrackTable.Coordinator())
        #expect(page.backButton.isHidden && page.backdrop.veil.isHidden && page.backdrop.gridBlur.isHidden)
    }
}
#endif
