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
        // A cover that stays in the first row at every size.
        let third = try #require(collection.layoutAttributesForItem(at: IndexPath(item: 2, section: 0))).frame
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

    @Test func aPinchKeepsTheCoverUnderThePointerAcrossRows() async throws {
        for (start, item) in [(CGFloat(900), 27), (-1000, 8)] {
            let (window, host, collection, coordinator) = makeHosted(albumCount: 400)
            defer { window.close() }
            try await Task.sleep(for: .milliseconds(100)) // the first reload pins the grid to its top
            let clip = host.scroll.contentView
            clip.scroll(to: NSPoint(x: 0, y: max(start, -clip.contentInsets.top)))
            host.scroll.reflectScrolledClipView(clip)
            settle(window)
            let cover = try #require(collection.layoutAttributesForItem(at: IndexPath(item: item, section: 0))).frame
            let point = NSPoint(x: cover.midX, y: cover.minY + 40)
            let onScreen = point.y - clip.bounds.minY
            coordinator.magnify(by: 0, phase: .began, at: point, in: collection)
            var columns: Set<Int> = []
            for size in [190.0, 230, 280, 200, 170] {
                coordinator.updateZoom(size, in: collection)
                columns.insert(coordinator.columns)
                let now = try #require(collection.layoutAttributesForItem(at: IndexPath(item: item, section: 0))).frame
                let pointed = now.minY + 40 / cover.width * now.width - clip.bounds.minY
                let atTop = clip.bounds.minY <= -clip.contentInsets.top + 0.5
                #expect(abs(pointed - onScreen) < 1 || (atTop && pointed < onScreen), "item \(item) at \(size)")
            }
            #expect(columns.count > 2, "the pinch changed rows")
            coordinator.updateZoom(230, in: collection)
            coordinator.finishZoom()
            let origin = clip.bounds.minY
            try await Task.sleep(for: .seconds(AlbumGridStyle.pinchReflow + 0.1))
            #expect(abs(clip.bounds.minY - origin) < 0.5, "the end of the glide leaves the grid where the fingers did")
        }
    }

    /// Stops Core Animation's clock around a change, to compare what is shown right before and after.
    private func frozen(_ window: NSWindow, _ change: () throws -> Void) rethrows {
        let layer = window.contentView?.layer
        let now = layer?.convertTime(CACurrentMediaTime(), from: nil) ?? 0
        layer?.speed = 0
        layer?.timeOffset = now
        CATransaction.flush()
        try change()
        layer?.speed = 1
        layer?.timeOffset = 0
        layer?.beginTime = 0
        layer?.beginTime = (layer?.convertTime(CACurrentMediaTime(), from: nil) ?? 0) - now
        CATransaction.flush()
    }

    /// Covers on their way out, which AppKit no longer knows.
    private func standIns(in collection: AlbumCollectionView) -> [NSView] {
        let known = Set(collection.visibleItems().map { ObjectIdentifier($0.view) })
        return collection.subviews.filter { $0 is AccessibleAlbumTileView && !known.contains(ObjectIdentifier($0)) && !$0.isAccessibilityElement() }
    }

    /// The covers drawn in the viewport, by item, as Core Animation shows them.
    private func shown(_ host: UnderToolbarHost, _ collection: AlbumCollectionView) -> [Int: NSPoint] {
        var result: [Int: NSPoint] = [:]
        let tiles = collection.visibleItems().compactMap { item in collection.indexPath(for: item).map { ($0.item, item.view) } }
        let leaving = standIns(in: collection).compactMap { view in
            (view.accessibilityLabel()?.split(separator: ",").first?.split(separator: " ").last).flatMap { Int($0) }.map { ($0, view) }
        }
        for (index, view) in tiles + leaving {
            guard let layer = view.layer else { continue }
            let origin = (layer.presentation() ?? layer).position
            let frame = NSRect(origin: origin, size: view.frame.size)
            if frame.intersects(collection.visibleRect) {
                result[index] = NSPoint(x: origin.x - collection.visibleRect.minX, y: origin.y - collection.visibleRect.minY)
            }
        }
        return result
    }

    /// `true`: the window is resized. `false`: the sidebar is, so only the panel is.
    @Test(arguments: [true, false])
    func columnChangesGlideFromWhatIsShownWithoutQueueing(window resizesWindow: Bool) async throws {
        let (window, host, collection, coordinator) = makeHosted(albumCount: 400)
        defer { window.close() }
        coordinator.reducesMotion = { false }
        try await Task.sleep(for: .milliseconds(100))
        func resize(_ width: CGFloat) {
            if resizesWindow { window.setContentSize(NSSize(width: width, height: 700)) } else {
                host.frame = NSRect(x: 1000 - width, y: 0, width: width, height: host.frame.height)
            }
            window.contentView?.layoutSubtreeIfNeeded()
        }
        let atRest = shown(host, collection)
        let columns = coordinator.columns
        for width in [CGFloat(800), 600, 850] {
            try await Task.sleep(for: .milliseconds(60))
            try frozen(window) {
                let before = shown(host, collection)
                resize(width)
                CATransaction.flush()
                let after = shown(host, collection)
                #expect(coordinator.isWrapping)
                // A narrower panel cuts its right side off at once.
                for (index, old) in before where old.x < collection.visibleRect.width {
                    let new = try #require(after[index], "cover \(index), \(old), disappeared at \(width)")
                    #expect(hypot(new.x - old.x, new.y - old.y) < 1, "cover \(index) jumped at \(width)")
                }
            }
        }
        #expect(coordinator.columns < columns && !atRest.isEmpty)
        let moving = collection.visibleItems().filter { ($0 as? AlbumTile)?.isGliding == true }
        #expect(!moving.isEmpty && moving.count < 80, "only what is seen moves")
        // After the last change's glide, everything is in place and nothing is held.
        try await Task.sleep(for: .seconds(AlbumGridStyle.windowReflow + 0.5))
        #expect(!coordinator.isWrapping && standIns(in: collection).isEmpty)
        #expect(!collection.visibleItems().contains { ($0 as? AlbumTile)?.isGliding == true })
        try expectFirstRowBelowBar(host, collection, "after the glides")
    }

    /// Drags the panel through these widths, one step per frame, and samples where covers are drawn.
    private func paths(_ widths: [CGFloat], window resizesWindow: Bool, in window: NSWindow, _ host: UnderToolbarHost,
                       _ collection: AlbumCollectionView) async throws -> [Int: [CGFloat]] {
        var paths: [Int: [CGFloat]] = [:]
        for width in widths {
            if resizesWindow { window.setContentSize(NSSize(width: width, height: 700)) } else {
                host.frame = NSRect(x: 1000 - width, y: 0, width: width, height: host.frame.height)
            }
            window.contentView?.layoutSubtreeIfNeeded()
            CATransaction.flush()
            for (index, place) in shown(host, collection) { paths[index, default: []].append(place.x) }
            try await Task.sleep(for: .milliseconds(16))
        }
        return paths
    }

    /// How many times a path turns back by more than a point.
    private func turns(_ path: [CGFloat]) -> Int {
        var count = 0, direction: CGFloat = 0
        var extreme = path.first ?? 0
        for x in path {
            let move = x - extreme
            if direction == 0 {
                if abs(move) > 1 { direction = move > 0 ? 1 : -1; extreme = x }
            } else if move * direction >= 0 {
                extreme = x
            } else if abs(move) > 1 {
                count += 1; direction = -direction; extreme = x
            }
        }
        return count
    }

    /// Four columns become three below 742 points: 4 covers of 160, 3 gaps of 18, 2 margins of 24.
    @Test(arguments: [true, false], [true, false])
    func aDragSendsEachCoverAlongOnePath(window resizesWindow: Bool, shrinking: Bool) async throws {
        let (window, host, collection, coordinator) = makeHosted(albumCount: 400)
        defer { window.close() }
        coordinator.reducesMotion = { false }
        try await Task.sleep(for: .milliseconds(100))
        let start: CGFloat = shrinking ? 900 : 600, threshold: CGFloat = shrinking ? 740 : 745
        _ = try await paths([start], window: resizesWindow, in: window, host, collection)
        try await Task.sleep(for: .seconds(AlbumGridStyle.windowReflow + 0.3))
        coordinator.resizesLive = { true }
        func drag(_ from: CGFloat, _ to: CGFloat) async throws -> [Int: [CGFloat]] {
            try await paths(Array(stride(from: from, through: to, by: from > to ? -5 : 5)),
                            window: resizesWindow, in: window, host, collection)
        }
        let step: CGFloat = shrinking ? 5 : -5
        let ahead = try await drag(start, threshold + step)
        #expect(coordinator.columns == (shrinking ? 4 : 3))
        let across = try await drag(threshold, shrinking ? 600 : 900)
        #expect(coordinator.columns == (shrinking ? 3 : 4))
        for index in 0..<8 {
            let before = try #require(ahead[index]), after = try #require(across[index])
            #expect(turns(before) == 0 && turns(after) == 0, "cover \(index) went back and forth")
            // Only a cover pushed one place right had drifted left first, as the gutters tightened.
            let pushed = shrinking && after.last! > after.first! + 1
            #expect(turns(before + after) <= (pushed ? 1 : 0), "cover \(index) over the whole drag")
        }
        // The last cover of the row crosses to the other side, the first one is the landmark.
        let crossing = try #require(across[3])
        #expect(abs(crossing.last! - (shrinking ? 24 : 24 + 3 * 178)) < 4)
        #expect(turns(ahead[0]! + across[0]!) == 0)
        // Released: the space is shared out once, outwards.
        coordinator.resizesLive = { false }
        let width = host.scroll.contentView.bounds.width
        let settled = AlbumGridLayout(width: Double(width), artworkSize: 160)
        var release: [Int: [CGFloat]] = [:]
        for _ in 0..<60 {
            CATransaction.flush()
            for (index, place) in shown(host, collection) { release[index, default: []].append(place.x) }
            try await Task.sleep(for: .milliseconds(16))
        }
        for index in 0..<8 {
            let path = try #require(release[index])
            #expect(turns(path) == 0)
            #expect(abs(path.last! - settled.frame(of: index).minX) < 1, "cover \(index) ends at its place")
        }
        try expectFirstRowBelowBar(host, collection, "released")
    }

    @Test func draggingBackOverTheThresholdTurnsOnceWithoutOvershoot() async throws {
        let (window, host, collection, coordinator) = makeHosted(albumCount: 400)
        defer { window.close() }
        coordinator.reducesMotion = { false }
        window.setContentSize(NSSize(width: 745, height: 700))
        try await Task.sleep(for: .seconds(AlbumGridStyle.windowReflow + 0.3))
        coordinator.resizesLive = { true }
        // 4, 3, then 4 again while the covers are still gliding.
        let widths = [745, 743, 741, 739, 737, 739, 741, 743, 745].map { CGFloat($0) } + Array(repeating: 745, count: 30)
        let paths = try await paths(widths, window: true, in: window, host, collection)
        #expect(coordinator.columns == 4)
        for index in 0..<8 {
            let path = try #require(paths[index])
            let four = AlbumGridLayout(width: 742, artworkSize: 160).frame(of: index).minX
            let three = AlbumGridLayout(width: 742, artworkSize: 160, maxSpread: 0)
            let other = three.margin + CGFloat(index % 3) * 178
            #expect(turns(path) <= 1, "cover \(index)")
            #expect(path.allSatisfy { $0 > min(four, other) - 2 && $0 < max(four, other) + 4 }, "cover \(index) overshot")
            #expect(abs(path.last! - four) < 2)
        }
    }

    @Test func reduceMotionDragsWithoutGliding() async throws {
        let (window, host, collection, coordinator) = makeHosted(albumCount: 400)
        defer { window.close() }
        coordinator.reducesMotion = { true }
        window.setContentSize(NSSize(width: 800, height: 700))
        try await Task.sleep(for: .milliseconds(100))
        coordinator.resizesLive = { true }
        let paths = try await paths([800, 760, 742, 741, 700, 600], window: true, in: window, host, collection)
        #expect(turns(paths[0]!) == 0 && paths[0]!.last == 24)
        #expect(paths[3]!.suffix(3) == [24, 24, 24], "in its new row at once")
        #expect(!coordinator.isWrapping && !collection.visibleItems().contains { ($0 as? AlbumTile)?.isGliding == true })
        coordinator.resizesLive = { false }
        coordinator.reflow(collection, settles: true)
        #expect(!collection.visibleItems().contains { ($0 as? AlbumTile)?.isGliding == true })
        window.contentView?.layoutSubtreeIfNeeded()
        let first = try #require(collection.layoutAttributesForItem(at: IndexPath(item: 0, section: 0))).frame.minX
        #expect(abs(Double(first) - AlbumGridLayout(width: 600, artworkSize: 160).margin) < 0.01)
    }

    @Test func aCoverSentOutOfTheViewportGlidesOutThenIsGone() async throws {
        let (window, host, collection, coordinator) = makeHosted(albumCount: 400)
        defer { window.close() }
        coordinator.reducesMotion = { false }
        try await Task.sleep(for: .milliseconds(100))
        #expect(standIns(in: collection).isEmpty)
        window.setContentSize(NSSize(width: 480, height: 700))
        window.contentView?.layoutSubtreeIfNeeded()
        let leaving = standIns(in: collection)
        #expect(!leaving.isEmpty && leaving.count < 30)
        for view in leaving {
            #expect(!view.frame.intersects(collection.visibleRect))
            #expect(view.layer?.animationKeys()?.contains { $0.hasPrefix(AlbumTile.glidePrefix) } == true)
        }
        try await Task.sleep(for: .seconds(AlbumGridStyle.windowReflow + 0.1))
        #expect(standIns(in: collection).isEmpty)
    }

    @Test func aSizeChosenInTheMenuGrowsFromTheOldOne() async throws {
        let (window, host, collection, coordinator) = makeHosted(albumCount: 400)
        defer { window.close() }
        coordinator.reducesMotion = { false }
        try await Task.sleep(for: .milliseconds(100))
        let tile = try #require(collection.item(at: 0)).view
        let width = tile.frame.width
        frozen(window) {
            coordinator.artworkSize = 280
            coordinator.reflow(collection)
            CATransaction.flush()
            let drawn = tile.layer?.presentation()?.frame.width ?? 0
            #expect(tile.frame.width == 280 && abs(drawn - width) < 1)
        }
        try await Task.sleep(for: .seconds(AlbumGridStyle.windowReflow + 0.5))
        #expect(tile.layer?.presentation()?.frame.width == 280)
        try expectFirstRowBelowBar(host, collection, "after the menu")
    }

    @Test func reduceMotionRearrangesAtOnce() throws {
        let (window, host, collection, coordinator) = makeHosted(albumCount: 400)
        defer { window.close() }
        coordinator.reducesMotion = { true }
        let columns = coordinator.columns
        window.setContentSize(NSSize(width: 600, height: 700))
        window.contentView?.layoutSubtreeIfNeeded()
        coordinator.updateZoom(280, in: collection)
        coordinator.finishZoom()
        #expect(coordinator.columns < columns && !coordinator.isWrapping)
        #expect(!collection.visibleItems().contains { ($0 as? AlbumTile)?.isGliding == true })
        try expectFirstRowBelowBar(host, collection, "reduced motion")
    }

    @Test func aPinchTakesHoldOfACoverStillGliding() async throws {
        let (window, host, collection, coordinator) = makeHosted(albumCount: 400)
        defer { window.close() }
        coordinator.reducesMotion = { false }
        try await Task.sleep(for: .milliseconds(100))
        host.scroll.contentView.scroll(to: NSPoint(x: 0, y: 900))
        settle(window)
        CATransaction.flush()
        window.setContentSize(NSSize(width: 800, height: 700))
        window.contentView?.layoutSubtreeIfNeeded()
        CATransaction.flush()
        try await Task.sleep(for: .milliseconds(50))
        var held = 0
        var place = NSPoint.zero
        try frozen(window) {
            let before = shown(host, collection)
            held = try #require(before.filter { $0.value.y > 200 && $0.value.y < 500 }.keys.min())
            place = try #require(before[held])
            let point = NSPoint(x: place.x + 60, y: place.y + 60 + collection.visibleRect.minY)
            coordinator.magnify(by: 0, phase: .began, at: point, in: collection)
            coordinator.updateZoom(coordinator.artworkSize + 1, in: collection)
            CATransaction.flush()
            let after = shown(host, collection)
            for (index, old) in before {
                let new = try #require(after[index], "cover \(index) disappeared")
                #expect(hypot(new.x - old.x, new.y - old.y) < 1, "cover \(index) jumped")
            }
        }
        let frame = try #require(collection.layoutAttributesForItem(at: IndexPath(item: held, section: 0))).frame
        #expect(abs(frame.minY - host.scroll.contentView.bounds.minY - place.y) < 25, "it settles under the pointer")
        coordinator.finishZoom()
    }

    @Test func pinchEventsMergeIntoTheLatestSize() async throws {
        let (window, _, collection, coordinator) = makeHosted(albumCount: 400)
        defer { window.close() }
        var sizes: [Double] = []
        coordinator.onArtworkSize = { sizes.append($0) }
        let point = NSPoint(x: 300, y: 300)
        coordinator.magnify(by: 0, phase: .began, at: point, in: collection)
        for _ in 0..<40 { coordinator.magnify(by: 0.005, phase: .changed, at: point, in: collection) }
        #expect(sizes.count < 5, "not one layout per event")
        coordinator.magnify(by: 0, phase: .ended, at: point, in: collection)
        let expected = 160 * exp(0.2 * AlbumGridStyle.pinchSpeed)
        #expect(abs(coordinator.artworkSize - expected) < 1e-6, "the end applies what was waiting")
    }
}
#endif
