#if os(macOS)
import AppKit
import AppLogic
import MacTheme
import Testing
@testable import AppUI

@MainActor
@Suite(.serialized) struct AlbumGridLayoutMacTests {
    private func makeAlbums(count: Int) -> [AlbumInfo] {
        (0..<count).map { index in
            AlbumInfo(
                id: "album-\(index)",
                title: "Album \(index)",
                year: "2024",
                artworkKey: nil,
                rows: [],
                durationMs: 0,
                artist: "Artist \(index)"
            )
        }
    }

    private func makeGrid(width: CGFloat, albumCount: Int, artworkSize: Double = 160) throws -> (NSScrollView, AlbumCollectionView, AlbumBrowser.Coordinator) {
        let coordinator = AlbumBrowser.Coordinator()
        coordinator.albums = makeAlbums(count: albumCount)
        coordinator.artworkSize = artworkSize
        let scroll = AlbumBrowser.makeScroll(coordinator: coordinator)
        scroll.scrollerStyle = .overlay
        scroll.frame = NSRect(x: 0, y: 0, width: width, height: 800)
        let collection = try #require(scroll.documentView as? AlbumCollectionView)
        collection.frame = NSRect(x: 0, y: 0, width: width, height: 800)
        scroll.layoutSubtreeIfNeeded()
        coordinator.reflow(collection, reload: true)
        collection.layoutSubtreeIfNeeded()
        return (scroll, collection, coordinator)
    }

    @Test func offscreenCollectionPlacesExactColumnsAndSymmetricDynamicMargins() throws {
        for width in [800.0, 1000.0, 1400.0] {
            let expected = AlbumGridLayout(width: width, artworkSize: 160)
            let (_, collection, coordinator) = try makeGrid(width: width, albumCount: expected.columns * 2 + 2)
            #expect(coordinator.columns == expected.columns)

            let layout = try #require(collection.collectionViewLayout as? AlbumGridFlowLayout)
            #expect(abs(Double(layout.sectionInset.left) - expected.margin) < 1e-3)
            #expect(abs(Double(layout.sectionInset.right) - expected.margin) < 1e-3)
            #expect(abs(Double(layout.sectionInset.top) - AlbumArtworkStyle.gridMargin) < 1e-6)
            #expect(abs(Double(layout.sectionInset.bottom) - AlbumArtworkStyle.gridMargin) < 1e-6)

            var firstRowY: CGFloat?
            for col in 0..<expected.columns {
                let attrs = try #require(collection.layoutAttributesForItem(at: IndexPath(item: col, section: 0)))
                if let y = firstRowY {
                    #expect(abs(attrs.frame.minY - y) < 1e-3)
                } else {
                    firstRowY = attrs.frame.minY
                }
                let expectedX = expected.margin + Double(col) * (expected.tileWidth + expected.columnGap)
                #expect(abs(Double(attrs.frame.minX) - expectedX) < 1e-3)
                #expect(abs(Double(attrs.frame.width) - expected.tileWidth) < 1e-3)
            }

            let lastInFirstRow = try #require(collection.layoutAttributesForItem(at: IndexPath(item: expected.columns - 1, section: 0)))
            #expect(abs(Double(lastInFirstRow.frame.maxX) - (width - expected.margin)) < 1e-3)

            // Incomplete last row keeps the exact left-aligned column positions of full rows.
            for col in 0..<2 {
                let fullRowAttrs = try #require(collection.layoutAttributesForItem(at: IndexPath(item: col, section: 0)))
                let lastRowAttrs = try #require(collection.layoutAttributesForItem(at: IndexPath(item: expected.columns * 2 + col, section: 0)))
                #expect(abs(lastRowAttrs.frame.minX - fullRowAttrs.frame.minX) < 1e-3)
                #expect(lastRowAttrs.frame.minY > fullRowAttrs.frame.minY)
            }

            let elementAttrs = layout.layoutAttributesForElements(in: collection.bounds).filter { $0.representedElementCategory == .item }
            #expect(elementAttrs.count == expected.columns * 2 + 2)
        }
    }

    @Test func fewerAlbumsThanColumnsStayLeftAlignedAtDynamicMargin() throws {
        let width = 1000.0
        let expected = AlbumGridLayout(width: width, artworkSize: 160)
        #expect(expected.columns > 2)

        let (_, collection, _) = try makeGrid(width: width, albumCount: 2)
        let first = try #require(collection.layoutAttributesForItem(at: IndexPath(item: 0, section: 0)))
        let second = try #require(collection.layoutAttributesForItem(at: IndexPath(item: 1, section: 0)))

        #expect(abs(first.frame.minY - second.frame.minY) < 1e-3)
        #expect(abs(Double(first.frame.minX) - expected.margin) < 1e-3)
        #expect(abs(Double(second.frame.minX) - (expected.margin + expected.tileWidth + expected.columnGap)) < 1e-3)
        #expect(abs(Double(first.frame.width) - expected.tileWidth) < 1e-3)
        #expect(abs(Double(second.frame.width) - expected.tileWidth) < 1e-3)
    }

    /// A grid as the app builds it (toolbar host, frosted bar, sort button) in a window never shown.
    private func makeHosted(albumCount: Int, kind: PageLayout.GridKind = .albums)
        -> (NSWindow, UnderToolbarHost, AlbumCollectionView, AlbumBrowser.Coordinator) {
        let coordinator = AlbumBrowser.Coordinator()
        coordinator.kind = kind
        coordinator.albums = makeAlbums(count: albumCount)
        let host = AlbumBrowser.makeHost(coordinator: coordinator)
        host.scroll.scrollerStyle = .overlay
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
        let window = NSWindow(contentRect: root.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = root
        host.frame = NSRect(x: 0, y: 0, width: 1000, height: 700 - CGFloat(titleBarHeight))
        host.autoresizingMask = [.width, .height]
        root.addSubview(host)
        let collection = host.scroll.documentView as! AlbumCollectionView
        settle(window)
        coordinator.reflow(collection, reload: true)
        settle(window)
        return (window, host, collection, coordinator)
    }

    private func settle(_ window: NSWindow) {
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        window.contentView?.layoutSubtreeIfNeeded()
    }

    private func expectFirstRowBelowBar(_ host: UnderToolbarHost, _ collection: AlbumCollectionView,
                                        _ label: String) throws {
        let top = CGFloat(titleBarHeight) + TranslucentPageHeaderBar.height
        #expect(host.scroll.contentInsets.top == top, "\(label): inset")
        #expect(abs(host.scroll.contentView.bounds.minY + top) < 0.5, "\(label): origin")
        let bar = try #require(host.headerBar)
        let first = try #require(collection.layoutAttributesForItem(at: IndexPath(item: 0, section: 0))).frame
        // Window coordinates grow upward: the row's top edge must be below the bar's bottom edge.
        #expect(collection.convert(first, to: nil).maxY <= bar.convert(bar.bounds, to: nil).minY + 0.5,
                "\(label): row under the bar")
    }

    @Test(arguments: [PageLayout.GridKind.albums, .playlists, .games])
    func firstRowStaysBelowTheFrostedBarThroughResizes(kind: PageLayout.GridKind) throws {
        let (window, host, collection, coordinator) = makeHosted(albumCount: 60, kind: kind)
        defer { window.close() }
        #expect(host.headerBar === coordinator.headerBar)
        #expect(host.headerBar?.subviews.contains { $0 === coordinator.sectionControls } == true)
        try expectFirstRowBelowBar(host, collection, "at rest")
        for size in [NSSize(width: 1000, height: 420), NSSize(width: 1000, height: 900),
                     NSSize(width: 620, height: 900), NSSize(width: 1500, height: 500)] {
            window.setContentSize(size)
            settle(window)
            try expectFirstRowBelowBar(host, collection, "\(size)")
        }
    }

    @Test func pinchingFromTheTopKeepsTheFirstRowBelowTheBar() throws {
        let (window, host, collection, coordinator) = makeHosted(albumCount: 60)
        defer { window.close() }
        let third = try #require(collection.layoutAttributesForItem(at: IndexPath(item: 8, section: 0))).frame
        let point = NSPoint(x: third.midX, y: third.midY)
        coordinator.magnify(by: 0, phase: .began, at: point, in: collection)
        for delta in [0.15, 0.15, 0.15, -0.2, 0.1] {
            coordinator.magnify(by: delta, phase: .changed, at: point, in: collection)
            settle(window)
            try expectFirstRowBelowBar(host, collection, "pinch \(coordinator.artworkSize)")
        }
        coordinator.magnify(by: 0, phase: .ended, at: point, in: collection)
    }

    private func showControls(_ host: UnderToolbarHost, _ coordinator: AlbumBrowser.Coordinator, counter: String? = nil) throws -> SectionControlsMac {
        let controls = try #require(coordinator.sectionControls)
        controls.show(SectionControls(scope: .page("albums"), counter: counter, text: "", onText: { _ in }))
        let bar = try #require(host.headerBar)
        bar.layoutSubtreeIfNeeded()
        controls.layoutSubtreeIfNeeded()
        return controls
    }

    @Test func theLoupesHighlightEndsJustInsideTheToolbarSearch() throws {
        let (window, host, _, coordinator) = makeHosted(albumCount: 4, kind: .playlists)
        defer { window.close() }
        let bar = try #require(host.headerBar)
        // The toolbar's search field, as MacChrome places it, in the bar's coordinates.
        let windowWidth = bar.bounds.width + SectionControlsStyle.pageRightGap
        let searchRight = floor(windowWidth - CGFloat(WindowChromeMetrics.searchFieldTrailing)) + CGFloat(WindowChromeMetrics.searchFieldWidth)
        let edge = searchRight - SectionControlsStyle.searchInset
        for counter in [nil, "104 songs"] {
            let controls = try showControls(host, coordinator, counter: counter)
            let loupe = bar.convert(controls.loupe.bounds, from: controls.loupe)
            #expect(loupe.midY == bar.bounds.midY && loupe.height == 20 && loupe.width == 22)
            #expect(loupe.maxX == edge, "its highlight fills its bounds")
            let menu = bar.convert(controls.menuButton.bounds, from: controls.menuButton)
            #expect(loupe.minX - menu.maxX == 16)
            #expect(controls.loupe.corners == SectionControlsStyle.corners(inTopRightPanelCorner: false, panelRadius: 0))
            #expect(controls.menuButton.corners.topRight == 3)
        }
        let controls = try showControls(host, coordinator)
        controls.openFilter()
        bar.layoutSubtreeIfNeeded()
        controls.layoutSubtreeIfNeeded()
        let field = bar.convert(controls.filterView.bounds, from: controls.filterView)
        #expect(field.maxX == edge, "opening keeps the edge")
        #expect(controls.filterView.inTopRightPanelCorner)
    }

    @Test func anEmptyFilteredGridLeavesItsControlsClickable() throws {
        let (window, host, _, coordinator) = makeHosted(albumCount: 0)
        defer { window.close() }
        coordinator.showEmpty(.noResults("albums", "zzz"), in: host)
        settle(window)
        let cover = try #require(host.emptyCover)
        let bar = try #require(host.headerBar)
        #expect(cover.convert(cover.bounds, to: nil).maxY <= bar.convert(bar.bounds, to: nil).minY + 0.5)
        let controls = try showControls(host, coordinator, counter: "No items")
        #expect(controls.isReachable)
        coordinator.showEmpty(nil, in: host)
        #expect(host.emptyCover == nil && cover.superview == nil)
    }

    @Test func aFilteredGridPlaysItsRowsAndOpensTheWholeAlbum() throws {
        let (window, host, collection, coordinator) = makeHosted(albumCount: 0)
        defer { window.close() }
        let rows = ["One", "Two"].map { TrackRow(id: $0, title: $0, artist: "A", album: "Alpha", number: "", year: "", duration: "", path: "/\($0)") }
        let whole = AlbumInfo(id: "alpha", title: "Alpha", year: "", rows: rows, durationMs: 0, artist: "A")
        var kept = whole
        kept.rows = [rows[1]]
        var played: [[String]] = []
        var browser = AlbumBrowser(albums: [kept], artworkFolder: nil, query: "", onSelect: { _ in },
                                   onPlay: { _, queue in played.append(queue.map(\.id)) })
        browser.pageAlbums = [whole]
        browser.update(host, coordinator: coordinator)
        settle(window)
        coordinator.playAlbum(at: IndexPath(item: 0, section: 0))
        #expect(played == [["Two"]])
        coordinator.openPage(0, in: collection, animated: false)
        #expect(coordinator.overlay.page?.album?.rows.map(\.id) == ["One", "Two"])
        #expect(coordinator.sectionControls?.isReachable == false, "the page covers the bar")
        coordinator.cancelPage(in: collection)
    }

    @Test func aFastPinchAcrossColumnsKeepsSizingWhileCoversGlide() throws {
        let (window, host, collection, coordinator) = makeHosted(albumCount: 60, kind: .playlists)
        defer { window.close() }
        let layout = try #require(collection.collectionViewLayout as? AlbumGridFlowLayout)
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let width = Double(host.scroll.contentView.bounds.width)
        let second = IndexPath(item: 4, section: 0)
        func glides() -> [CABasicAnimation] {
            guard let layer = collection.item(at: second)?.view.layer else { return [] }
            return (layer.animationKeys() ?? []).filter { $0.hasPrefix(AlbumTile.glidePrefix) }.sorted()
                .compactMap { layer.animation(forKey: $0) as? CABasicAnimation }
        }
        func pinch(to size: Double, columns: Int) throws {
            coordinator.updateZoom(size, in: collection)
            let expected = AlbumGridLayout(width: width, artworkSize: size)
            #expect(expected.columns == columns)
            #expect(coordinator.columns == columns)
            #expect(abs(Double(layout.itemSize.width) - expected.tileWidth) < 0.01, "size follows at once")
            #expect(abs(Double(layout.sectionInset.left) - expected.margin) < 0.01)
            let view = try #require(collection.item(at: second)).view
            #expect(abs(Double(view.frame.width) - expected.tileWidth) < 0.5, "the tile itself is not held back")
        }
        coordinator.updateZoom(270, in: collection)
        collection.item(at: second)?.view.layer?.removeAllAnimations()
        let view = try #require(collection.item(at: second)).view
        let before = try #require(view.layer).position
        try pinch(to: 220, columns: 4)
        if !reduced {
            // Item 4 moves up a row: its glide starts exactly where it was.
            let glide = try #require(glides().last)
            let offset = try #require(glide.fromValue as? NSValue).pointValue
            let now = try #require(view.layer).position
            #expect(abs(now.x + offset.x - before.x) < 0.5)
            #expect(abs(now.y + offset.y - before.y) < 0.5)
            #expect(glide.isAdditive)
        }
        // Without waiting: a size step in the same row arrangement, then another threshold.
        try pinch(to: 210, columns: 4)
        try pinch(to: 170, columns: 5)
        #expect(glides().count == (reduced ? 0 : 2), "glides add up instead of restarting")
        coordinator.finishZoom()
        RunLoop.current.run(until: Date().addingTimeInterval(AlbumGridStyle.pinchReflow + 0.1))
        #expect(!coordinator.zoomActive)
    }

    @Test func aScrolledGridStillSlidesUnderTheGlass() {
        let (window, host, _, _) = makeHosted(albumCount: 80)
        defer { window.close() }
        let clip = host.scroll.contentView
        clip.scroll(to: NSPoint(x: 0, y: 200))
        host.scroll.reflectScrolledClipView(clip)
        window.setContentSize(NSSize(width: 1000, height: 600))
        settle(window)
        #expect(clip.bounds.minY > 0, "A scrolled grid is not pulled back to the top")
    }

    @Test func changingColumnsSlidesCoversAndKeepsTheBarAndMargins() throws {
        let (window, host, collection, coordinator) = makeHosted(albumCount: 40)
        defer { window.close() }
        #expect(!coordinator.isWrapping)
        let columns = coordinator.columns
        window.setContentSize(NSSize(width: 700, height: 700))
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(coordinator.columns < columns)
        #expect(coordinator.isWrapping != NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        // A resize step during the slide applies at once: the margins never wait for the animation.
        window.setContentSize(NSSize(width: 690, height: 700))
        window.contentView?.layoutSubtreeIfNeeded()
        let layout = try #require(collection.collectionViewLayout as? AlbumGridFlowLayout)
        let expected = AlbumGridLayout(width: Double(host.scroll.contentView.bounds.width), artworkSize: 160)
        #expect(abs(Double(layout.sectionInset.left) - expected.margin) < 1e-3)
        RunLoop.current.run(until: Date().addingTimeInterval(AlbumGridStyle.windowReflow + 0.1))
        #expect(!coordinator.isWrapping)
        try expectFirstRowBelowBar(host, collection, "after the slide")
    }

    /// What AppKit can leave behind: a document briefly as tall as the whole clip view, which lets
    /// the origin settle at zero, under the bars. A fitting document would be clamped back at once.
    private func driftUnderTheBar(_ host: UnderToolbarHost, _ collection: AlbumCollectionView) {
        let clip = host.scroll.contentView
        collection.setFrameSize(NSSize(width: collection.frame.width,
                                       height: max(collection.frame.height, clip.bounds.height)))
        clip.setBoundsOrigin(.zero)
        #expect(clip.bounds.minY == 0, "the drift must be in place for the test to mean anything")
    }

    @Test func theFirstUpdateShowsTheGridBelowTheBar() async throws {
        let (window, host, collection, coordinator) = makeHosted(albumCount: 0)
        defer { window.close() }
        driftUnderTheBar(host, collection)
        AlbumBrowser(albums: makeAlbums(count: 60), artworkFolder: nil, query: "", onSelect: { _ in })
            .update(host, coordinator: coordinator)
        // And again before AppKit's deferred layout, now that the grid scrolls.
        host.scroll.contentView.setBoundsOrigin(.zero)
        #expect(host.scroll.contentView.bounds.minY == 0)
        try await Task.sleep(for: .milliseconds(60))
        settle(window)
        try expectFirstRowBelowBar(host, collection, "first update")
    }

    @Test func wideningPastTheScrollableHeightKeepsTheFirstRowBelowTheBar() async throws {
        let (window, host, collection, coordinator) = makeHosted(albumCount: 12)
        defer { window.close() }
        window.setContentSize(NSSize(width: 620, height: 700))
        settle(window)
        try await Task.sleep(for: .seconds(AlbumGridStyle.windowReflow + 0.1))
        let room = host.scroll.contentView.bounds.height - host.scroll.contentInsets.top
        func contentHeight() -> CGFloat { collection.collectionViewLayout?.collectionViewContentSize.height ?? 0 }
        #expect(contentHeight() > room, "narrow: the grid scrolls")
        try expectFirstRowBelowBar(host, collection, "narrow")
        window.setContentSize(NSSize(width: 1500, height: 700))
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(coordinator.isWrapping != NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        // What the ending batch can do as the document shrinks.
        driftUnderTheBar(host, collection)
        try await Task.sleep(for: .seconds(AlbumGridStyle.windowReflow + 0.2))
        settle(window)
        #expect(!coordinator.isWrapping)
        #expect(contentHeight() < room, "wide: everything fits")
        try expectFirstRowBelowBar(host, collection, "wide")
    }

    @Test func draggingTheScrollerDuringTheSlideIsNotUndone() async throws {
        let (window, host, _, coordinator) = makeHosted(albumCount: 80)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(60))
        settle(window)
        let overlay = try #require(FloatingScroller.overlay(for: host.scroll))
        window.setContentSize(NSSize(width: 1400, height: 700))
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(coordinator.isWrapping != NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        // What a drag of the floating scroller does: it moves its own clip view.
        let travel = try #require(overlay.documentView).frame.height - overlay.contentView.bounds.height
        #expect(travel > 0)
        overlay.contentView.scroll(to: NSPoint(x: 0, y: travel / 2))
        let dragged = host.scroll.contentView.bounds.minY
        #expect(dragged > 0, "the grid followed the scroller")
        try await Task.sleep(for: .seconds(AlbumGridStyle.windowReflow + 0.2))
        settle(window)
        #expect(!coordinator.isWrapping)
        #expect(abs(host.scroll.contentView.bounds.minY - dragged) < 1, "never pulled back to the top")
    }

    @Test func aGridAnimatingItsColumnsIsReleasedWithItsPage() async throws {
        weak var released: AlbumBrowser.Coordinator?
        weak var releasedGrid: AlbumCollectionView?
        autoreleasepool {
            let (window, host, collection, coordinator) = makeHosted(albumCount: 40)
            released = coordinator
            releasedGrid = collection
            window.setContentSize(NSSize(width: 700, height: 700))
            settle(window)
            host.removeFromSuperview()
            window.close()
        }
        try await Task.sleep(for: .seconds(AlbumGridStyle.windowReflow + 0.3))
        #expect(released == nil)
        #expect(releasedGrid == nil)
    }
}
#endif
