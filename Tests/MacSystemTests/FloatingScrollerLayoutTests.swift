#if os(macOS)
import AppKit
import AppLogic
import MacTheme
import Testing
@testable import AppUI

/// Where the scrollbars sit, measured in a window that is never ordered in.
@MainActor
@Suite(.serialized) struct FloatingScrollerLayoutTests {
    private final class Flipped: NSView { override var isFlipped: Bool { true } }

    private let size = NSSize(width: 800, height: 600)
    private var panelRight: CGFloat { size.width - CGFloat(floatingPanelMargin) }
    private var panelTop: CGFloat { size.height - CGFloat(titleBarHeight) }
    private var panelBottom: CGFloat { CGFloat(floatingPanelMargin) }
    private let edge = CGFloat(ScrollerTrackStyle.edgeInset)
    private let band = CGFloat(ScrollerTrackStyle.topBand)

    private func makeWindow() -> (NSWindow, NSView) {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let root = NSView(frame: NSRect(origin: .zero, size: size))
        window.contentView = root
        return (window, root)
    }

    private func legacyScroll(_ document: NSView) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = false
        scroll.scrollerStyle = .legacy
        scroll.documentView = document
        return scroll
    }

    /// A list as the content panel lays it out: below the toolbar, inside the right and bottom margins.
    private func host(_ scroll: NSScrollView, x: CGFloat, width: CGFloat, in root: NSView) -> UnderToolbarHost {
        let host = UnderToolbarHost(scroll)
        host.frame = NSRect(x: x, y: panelBottom, width: width, height: panelTop - panelBottom)
        root.addSubview(host)
        return host
    }

    private func track(of host: UnderToolbarHost) throws -> NSRect {
        host.layoutSubtreeIfNeeded()
        host.scroll.tile()
        host.scroll.reflectScrolledClipView(host.scroll.contentView)
        FloatingScroller.attach(to: host.scroll)
        let overlay = try #require(FloatingScroller.overlay(for: host.scroll))
        #expect(!overlay.isHidden)
        #expect(overlay.verticalScroller != nil)
        return overlay.convert(overlay.bounds, to: nil)
    }

    @Test func reusedListMovesBothHeaderAndScroller() throws {
        let (window, root) = makeWindow()
        defer { window.close() }
        let table = NSTableView()
        table.addTableColumn(NSTableColumn(identifier: .init("2")))
        let header = TranslucentHeaderView(frame: NSRect(x: 0, y: 0, width: 0, height: TrackTableGeometry.headerHeight + TrackTableGeometry.underHeader))
        table.headerView = header
        table.frame = NSRect(x: 0, y: 0, width: 780, height: 3000)
        let list = host(legacyScroll(table), x: 0, width: panelRight, in: root)
        let coordinator = TrackTable.Coordinator()
        coordinator.table = table
        let controls = TrackControls(section: .init(scope: .page("songs"), text: "", onText: { _ in }),
                                     favoritesOnly: false, onFavorites: { _ in })
        let initial = try track(of: list)
        for kind in TrackListKind.allCases {
            coordinator.updateBar(in: list, kind: kind, controls: controls)
            let rect = try track(of: list)
            #expect(list.headerBar == nil)
            let clip = list.scroll.contentView
            #expect(abs(clip.bounds.minY + clip.contentInsets.top) < 0.5, "a list at its top stays there")
            #expect((header.sectionControls != nil) == kind.showsListControls)
            #expect(abs(rect.maxY - header.convert(header.plate, to: nil).minY) < 0.5)
            #expect(abs(initial.maxY - rect.maxY - (kind.showsListControls ? 18 : 0)) < 0.5)
        }
    }

    @Test func listTrackStartsUnderTheColumnHeader() throws {
        let (window, root) = makeWindow()
        defer { window.close() }
        let table = NSTableView()
        table.addTableColumn(NSTableColumn(identifier: .init("title")))
        table.headerView = TranslucentHeaderView()
        table.frame = NSRect(x: 0, y: 0, width: 780, height: 3000)
        let list = host(legacyScroll(table), x: 0, width: panelRight, in: root)
        let rect = try track(of: list)
        let header = try #require(table.headerView as? TranslucentHeaderView)
        let headerRect = header.convert(header.plate, to: nil)
        #expect(headerRect.height > 0)
        #expect(abs(rect.maxY - headerRect.minY) < 0.5, "flush with what the header draws")
        #expect(rect.maxY < panelTop)
        #expect(abs(rect.maxX - (panelRight - edge)) < 0.5)
        #expect(abs(rect.minY - panelBottom) < 0.5)
    }

    @Test func gridTrackStopsExactlyUnderTheFrostedBar() throws {
        let (window, root) = makeWindow()
        defer { window.close() }
        let grid = host(legacyScroll(Flipped(frame: NSRect(x: 0, y: 0, width: 780, height: 3000))),
                        x: 0, width: panelRight, in: root)
        grid.headerBar = TranslucentPageHeaderBar(scrollView: grid.scroll)
        grid.headerBarHeight = TranslucentPageHeaderBar.height
        let rect = try track(of: grid)
        #expect(TranslucentPageHeaderBar.height == 28)
        #expect(abs(rect.maxY - (panelTop - 28)) < 0.5)
        #expect(abs(rect.maxX - (panelRight - edge)) < 0.5)
        #expect(abs(rect.minY - panelBottom) < 0.5)
    }

    @Test func artistsPanesEachKeepTheirOwnScrollbar() throws {
        let (window, root) = makeWindow()
        defer { window.close() }
        let divider: CGFloat = 250
        let left = host(legacyScroll(Flipped(frame: NSRect(x: 0, y: 0, width: 230, height: 3000))),
                        x: 0, width: divider, in: root)
        left.restingTopPadding = 5

        let scroll = ArtistTrackList.ArtistScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = false
        scroll.scrollerStyle = .legacy
        scroll.documentView = Flipped(frame: NSRect(x: 0, y: 0, width: 500, height: 3000))
        let right = ArtistTrackList.ArtistPageHostView(scroll: scroll)
        right.frame = NSRect(x: divider + 1, y: panelBottom, width: panelRight - divider - 1, height: panelTop - panelBottom)
        root.addSubview(right)
        right.layoutSubtreeIfNeeded()
        scroll.tile()

        let leftTrack = try track(of: left)
        #expect(abs(leftTrack.maxX - (divider - edge)) < 0.5)
        #expect(abs(leftTrack.maxY - panelTop) < 0.5)
        #expect(abs(leftTrack.minY - panelBottom) < 0.5)

        let scroller = try #require(scroll.verticalScroller)
        #expect(!scroller.isHidden && scroller.isEnabled)
        let rightTrack = scroller.convert(scroller.bounds, to: nil)
        #expect(rightTrack.minX > divider + 1)
        #expect(abs(rightTrack.maxX - (panelRight - edge)) < 0.5)
        #expect(abs(rightTrack.maxY - (panelTop - band)) < 0.5)
        #expect(abs(rightTrack.minY - panelBottom) < 0.5)
        #expect(scroll.layer?.cornerRadius == CGFloat(floatingPanelRadius) && scroll.layer?.masksToBounds == true)
    }

    /// Paints the whole overlay through its mask, then looks for paint outside the rounded panel.
    @Test(arguments: [13.0, 23.0]) func thePanelMaskPaintsNothingOutsideTheRoundedPanel(_ radius: Double) throws {
        // An overlay flush with the panel's right edge, taller than the panel at both ends.
        let (width, height) = (16, 120)
        let panel = CGRect(x: -200, y: 10, width: 216, height: 100)
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setShouldAntialias(false)
        context.addPath(ScrollerTrackStyle.panelMask(panel: panel, radius: radius))
        context.clip()
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        // The panel grown by one point, concentric: room for the pixels its edge only touches.
        let rounded = CGPath(roundedRect: panel.insetBy(dx: -1, dy: -1), cornerWidth: radius + 1, cornerHeight: radius + 1, transform: nil)
        var painted = 0, outside = 0
        for row in 0..<height {
            for x in 0..<width where pixels[(row * width + x) * 4 + 3] > 0 {
                painted += 1
                // Bitmap rows run top to bottom.
                if !rounded.contains(CGPoint(x: Double(x) + 0.5, y: Double(height - row) - 0.5)) { outside += 1 }
            }
        }
        #expect(painted > 0)
        #expect(outside == 0)
        // Both corners are cut; the thumb's column stays whole between them.
        #expect(pixels[((height - 11) * width + width - 1) * 4 + 3] == 0)
        #expect(pixels[(10 * width + width - 1) * 4 + 3] == 0)
        #expect(pixels[(height / 2 * width + width - 1) * 4 + 3] == 255)
    }

    @Test func theFloatingScrollbarIsMaskedByThePanel() throws {
        let (window, root) = makeWindow()
        defer { window.close() }
        let list = host(legacyScroll(Flipped(frame: NSRect(x: 0, y: 0, width: 780, height: 3000))),
                        x: 0, width: panelRight, in: root)
        _ = try track(of: list)
        let overlay = try #require(FloatingScroller.overlay(for: list.scroll))
        let mask = try #require(overlay.layer?.mask as? CAShapeLayer)
        let path = try #require(mask.path)
        func painted(_ point: NSPoint) -> Bool { path.contains(overlay.convert(point, from: nil)) }
        #expect(!painted(NSPoint(x: panelRight - 0.5, y: panelBottom + 0.5)))
        #expect(!painted(NSPoint(x: panelRight - 0.5, y: panelTop - 0.5)))
        #expect(painted(NSPoint(x: panelRight - 0.5, y: (panelTop + panelBottom) / 2)))
        #expect(painted(NSPoint(x: panelRight - 8, y: panelBottom + CGFloat(floatingPanelRadius))))
    }

    @Test func theFloatingScrollbarLetsTheColumnEdgeKeepThePointer() throws {
        let (window, root) = makeWindow()
        defer { window.close() }
        let divider: CGFloat = 250
        let left = host(legacyScroll(Flipped(frame: NSRect(x: 0, y: 0, width: 230, height: 3000))),
                        x: 0, width: divider, in: root)
        let grabber = ColumnResizeGrabber(frame: NSRect(x: divider - 4, y: panelBottom, width: 9, height: panelTop - panelBottom))
        root.addSubview(grabber)
        let rect = try track(of: left)
        #expect(root.hitTest(NSPoint(x: divider - 2, y: rect.midY)) === grabber)
        let thumb = root.hitTest(NSPoint(x: divider - 10, y: rect.midY))
        #expect(thumb is NSScroller)
    }

    /// As the app builds Browse: the list and the edge's line inside a split pane, where the line
    /// installs its own grabber; only the floating scrollbar sits straight on the window.
    @Test func theFloatingScrollbarYieldsToAColumnEdgeNestedInASplitPane() throws {
        let (window, root) = makeWindow()
        defer { window.close() }
        let height = panelTop - panelBottom
        let split = NSSplitView(frame: NSRect(x: 0, y: panelBottom, width: panelRight, height: height))
        split.isVertical = true
        split.dividerStyle = .thin
        let sidebar = NSView(frame: NSRect(x: 0, y: 0, width: 150, height: height))
        let detail = NSView(frame: NSRect(x: 151, y: 0, width: panelRight - 151, height: height))
        split.addArrangedSubview(sidebar)
        split.addArrangedSubview(detail)
        root.addSubview(split)
        split.layoutSubtreeIfNeeded()
        let row = NSView(frame: detail.bounds)
        detail.addSubview(row)
        let list = legacyScroll(Flipped(frame: NSRect(x: 0, y: 0, width: 230, height: 3000)))
        let left = UnderToolbarHost(list)
        left.frame = NSRect(x: 0, y: 0, width: 250, height: height)
        row.addSubview(left)
        let wrapper = NSView(frame: NSRect(x: 250, y: 0, width: 1, height: height))
        row.addSubview(wrapper)
        let line = ColumnResizeLine(frame: wrapper.bounds)
        wrapper.addSubview(line)
        line.layoutSubtreeIfNeeded()
        #expect(line.grabber.superview === row, "nested, not a child of the window's content")

        let rect = try track(of: left)
        let edge = line.convert(line.bounds, to: nil)
        #expect(edge.minX > 300, "offset by the sidebar pane")
        #expect(abs(rect.maxX - edge.minX) < 0.5)
        #expect(root.hitTest(NSPoint(x: edge.minX - 2, y: rect.midY)) === line.grabber)
        let thumb = root.hitTest(NSPoint(x: edge.minX - 10, y: rect.midY))
        #expect(thumb is NSScroller)
        #expect(thumb?.isDescendant(of: try #require(FloatingScroller.overlay(for: list))) == true)
    }

    private func album(_ count: Int) -> AlbumInfo {
        let songs = (0..<count).map {
            TrackRow(id: "s\($0)", title: "Song \($0)", artist: "Artist", album: "Album", number: "\($0 + 1)",
                     year: "2026", duration: "3:00", path: "/fixture/\($0).mp3")
        }
        return AlbumInfo(id: "a", title: "Album", year: "2026", rows: songs, durationMs: 0, artist: "Artist")
    }

    fileprivate enum Dismissal { case close, cancel, cancelWhileOpening }

    @Test(arguments: [Dismissal.close, .cancel, .cancelWhileOpening])
    fileprivate func onlyThePageScrollbarWorksWhileItCoversTheGrid(_ dismissal: Dismissal) async throws {
        let (window, root) = makeWindow()
        defer { window.close() }
        let grid = host(legacyScroll(Flipped(frame: NSRect(x: 0, y: 0, width: 780, height: 3000))),
                        x: 0, width: panelRight, in: root)
        let resting = try track(of: grid)
        let floating = try #require(FloatingScroller.overlay(for: grid.scroll))
        let knob = NSPoint(x: resting.midX, y: resting.midY)
        func reachesGridScrollbar() -> Bool { root.hitTest(knob)?.isDescendant(of: floating) == true }
        #expect(reachesGridScrollbar())

        let overlay = AlbumPageOverlay()
        let collection = NSCollectionView()
        overlay.open("a", in: grid, grid: grid.scroll, source: nil, animated: dismissal == .cancelWhileOpening,
                     onClose: {}, fill: { page, image in page.show(album(60), image: image, folder: nil, onPlay: { _, _ in }) })
        let page = try #require(overlay.page)
        page.scroll.scrollerStyle = .legacy
        page.layoutSubtreeIfNeeded()
        page.scroll.tile()
        // A resize or a scroll of the grid behind must not bring its scrollbar back.
        grid.scroll.contentView.scroll(to: NSPoint(x: 0, y: 200))
        FloatingScroller.attach(to: grid.scroll)
        try await Task.sleep(for: .milliseconds(30))
        #expect(floating.isHidden)
        #expect(!reachesGridScrollbar())
        let scroller = try #require(page.scroll.verticalScroller)
        #expect(!scroller.isHiddenOrHasHiddenAncestor && scroller.isEnabled)

        switch dismissal {
        case .close: overlay.close(in: grid, grid: grid.scroll, target: nil, collection: collection)
        case .cancel, .cancelWhileOpening: overlay.cancel(in: grid, grid: grid.scroll, collection: collection)
        }
        let deadline = ContinuousClock.now + .seconds(3)
        while overlay.page != nil && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(overlay.page == nil && grid.overlay == nil)
        try await Task.sleep(for: .milliseconds(30))
        #expect(!floating.isHidden)
        #expect(reachesGridScrollbar())
        #expect(page.superview == nil)
    }

    @Test func albumPageTrackFollowsTheCompactHeader() throws {
        let page = AlbumPageView(frame: NSRect(x: 0, y: 0, width: 800, height: 680))
        page.topInset = 44
        let songs = (0..<60).map {
            TrackRow(id: "s\($0)", title: "Song \($0)", artist: "Artist", album: "Album", number: "\($0 + 1)",
                     year: "2026", duration: "3:00", path: "/fixture/\($0).mp3")
        }
        page.show(AlbumInfo(id: "a", title: "Album", year: "2026", rows: songs, durationMs: 0, artist: "Artist"),
                  image: nil, folder: nil, onPlay: { _, _ in })
        page.scroll.scrollerStyle = .legacy
        page.layoutSubtreeIfNeeded()
        page.scroll.tile()
        func track() throws -> NSRect {
            let scroller = try #require(page.scroll.verticalScroller)
            return page.convert(scroller.bounds, from: scroller) // flipped: y grows downward
        }
        let resting = try track()
        #expect(abs(resting.minY - (44 + band)) < 0.5)
        #expect(abs(resting.maxY - 680) < 0.5)
        #expect(abs(resting.maxX - (800 - edge)) < 0.5)

        page.scroll.contentView.scroll(to: NSPoint(x: 0, y: 900))
        page.scroll.reflectScrolledClipView(page.scroll.contentView)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        page.scroll.tile()
        #expect(!page.compactHeader.isHidden)
        #expect(abs(try track().minY - (44 + page.compactHeader.barHeight)) < 0.5)
    }
}
#endif
