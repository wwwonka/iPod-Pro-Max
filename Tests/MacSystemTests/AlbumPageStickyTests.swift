#if os(macOS)
import AppKit
import AppLogic
import MacTheme
import Testing
@testable import AppUI

/// The compact header of an album or playlist page, hosted without any window.
@MainActor
@Suite struct AlbumPageStickyTests {
    private let inset: CGFloat = 44

    private func songs(_ count: Int) -> [TrackRow] {
        (0..<count).map {
            TrackRow(id: "s\($0)", title: "Song \($0)", artist: "Artist", album: "Album", number: "\($0 + 1)",
                     year: "2026", duration: "3:00", path: "/fixture/\($0).mp3")
        }
    }

    private func album(_ id: String, _ count: Int) -> AlbumInfo {
        AlbumInfo(id: id, title: "Album \(id)", year: "2026", rows: songs(count), durationMs: 0, artist: "Artist")
    }

    private func makePage(count: Int = 60, playlist: Bool = false, coordinator: TrackTable.Coordinator? = nil) -> AlbumPageView {
        let page = AlbumPageView(frame: NSRect(x: 0, y: 0, width: 800, height: 680))
        if playlist { page.configurePlaylist(coordinator ?? TrackTable.Coordinator()) }
        page.topInset = inset
        page.show(album("a", count), image: nil, folder: nil, onPlay: { _, _ in })
        page.layoutSubtreeIfNeeded()
        return page
    }

    private func scroll(_ page: AlbumPageView, to offset: CGFloat) {
        page.scroll.contentView.scroll(to: NSPoint(x: 0, y: offset - inset))
        page.scroll.reflectScrolledClipView(page.scroll.contentView)
        // The bounds notification is delivered on the main queue; let it arrive.
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
    }

    @Test func revealingRedrawsAPageWhoseFilterWasClearedElsewhere() {
        let page = makePage(count: 5)
        page.controls.openFilter()
        page.controls.field.stringValue = "missing"
        page.controls.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        #expect(page.table.rows.isEmpty)
        // What going back to this page does: the filter is gone, the rows are not redrawn yet.
        page.albumDetail.filter("")
        #expect(page.table.rows.isEmpty)
        #expect(page.revealTrack("s3"))
        #expect(page.table.rows.count == 5)
    }

    @Test func filterMovesWithTheHeaderAndTakesEscapeFirst() {
        for playlist in [false, true] {
            let page = makePage(playlist: playlist)
            var cancelled = false
            page.onCancel = { cancelled = true }
            page.controls.openFilter()
            page.controls.field.stringValue = "Song"
            page.controls.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
            page.layoutSubtreeIfNeeded()
            #expect(page.controls.frame.minY == inset + 4)
            let threshold = page.header.actionsBottom
            for offset in [0, 5, 6, 20, threshold / 2, threshold - 1, threshold + 1, threshold - 2, 0] {
                scroll(page, to: offset)
                page.layoutSubtreeIfNeeded()
                #expect(!page.controls.isHiddenOrHasHiddenAncestor)
                #expect(page.controls.frame.minY >= inset)
                #expect(page.controls.frame.maxY <= inset + CompactHeaderStyle.height)
                #expect(page.controls.isOpen)
                if !page.compactHeader.isHidden {
                    #expect(page.controls.frame.midY == inset + 28)
                    #expect(page.controls.frame.maxX <= page.compactHeader.play.frame.minX)
                    #expect(page.compactHeader.title.frame.maxX <= page.controls.frame.minX)
                } else {
                    #expect(page.controls.frame.minY == inset + 4)
                    #expect(page.bounds.width - page.controls.frame.maxX == 16, "just inside the toolbar search")
                }
            }
            page.table.handleEscape()
            #expect(!cancelled && !page.controls.isOpen)
            page.table.handleEscape()
            #expect(cancelled)
        }
    }

    @Test func typingFromCompactKeepsFilterVisibleWhenThePageShrinks() throws {
        for playlist in [false, true] {
            let page = makePage(playlist: playlist)
            let window = NSWindow(contentRect: page.bounds, styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.contentView = page
            page.layoutSubtreeIfNeeded()
            scroll(page, to: 20)
            #expect(page.controls.isReachable)
            scroll(page, to: page.header.actionsBottom + 40)
            #expect(!page.compactHeader.isHidden)
            let field = page.controls.field
            page.controls.openFilter()
            let editor = try #require(field.currentEditor() as? NSTextView)
            #expect(page.controls.isReachable)
            editor.insertText("Song 59", replacementRange: NSRange(location: 0, length: 0))
            if playlist {
                // Playlist rows are supplied by ShownPage through PlaylistPage.
                page.show(album("a", 1), image: nil, folder: nil, onPlay: { _, _ in })
            }
            page.layoutSubtreeIfNeeded()
            #expect(page.table.rows.count == 1)
            #expect(page.compactHeader.isHidden)
            #expect(page.controls.frame.minY == inset + 4)
            #expect(!page.controls.isHiddenOrHasHiddenAncestor && page.controls.isOpen)
            #expect(page.controls.isReachable)
            #expect(window.firstResponder === editor)
            #expect(page.controls.field === field && field.stringValue == "Song 59")
        }
    }

    @Test func revealingHiddenSongClearsAlbumFiltersButKeepsSort() {
        let page = makePage()
        page.controls.menuButton.onChoice(.collection(.title))
        page.controls.menuButton.onChoice(.descending)
        page.controls.menuButton.onChoice(.onlyFavorites)
        page.layoutSubtreeIfNeeded()
        #expect(page.table.rows.isEmpty)
        #expect(!page.controls.isHiddenOrHasHiddenAncestor)
        #expect(!page.revealTrack("absent"))
        guard page.revealTrack("s1") else { Issue.record("Hidden song was not revealed"); return }
        #expect(page.table.rows.first?.id == "s59")
        #expect(page.table.rows[page.table.selectedRow].id == "s1")
        #expect(page.controls.counterText == nil)
    }

    @Test func albumFilterDrivesPlaybackAndEmptyState() {
        let page = makePage()
        var played: [TrackRow] = []
        page.show(album("a", 14), image: nil, folder: nil, onPlay: { _, rows in played = rows })
        page.controls.openFilter()
        page.controls.field.stringValue = "Song 1"
        page.controls.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        page.controls.menuButton.onChoice(.collection(.title))
        page.controls.menuButton.onChoice(.descending)
        page.header.onPlay()
        #expect(played.map(\.id) == ["s13", "s12", "s11", "s10", "s1"])
        #expect(played == page.table.rows)
        page.controls.menuButton.onChoice(.onlyFavorites)
        #expect(page.controls.counterText == "No items")
        #expect(page.table.isHidden)
    }

    @Test func removingVisibleDuplicateUsesItsOccurrenceEvenAfterRefresh() throws {
        let coordinator = TrackTable.Coordinator()
        coordinator.currentPlaylistID = "fixture"
        coordinator.subscriptionPlaylistID = "fixture"
        var second = songs(1)[0]
        second.subscriptionKey = "occurrence-2"
        coordinator.rows = [second]
        var removed: [String] = []
        coordinator.onRemoveFromPlaylist = { ids, _ in removed = ids }
        let page = makePage(count: 1, playlist: true, coordinator: coordinator)
        let menu = try #require(page.table.menuForRow(0))
        let index = menu.indexOfItem(withTitle: coordinator.removeTitle)
        try #require(index >= 0)
        coordinator.rows[0].subscriptionKey = "occurrence-1"
        menu.performActionForItem(at: index)
        #expect(removed == ["occurrence-2"])
    }

    @Test func collectionMenuPreservesEmptyAndPartialSelections() {
        for playlist in [false, true] {
            let coordinator = TrackTable.Coordinator()
            coordinator.rows = songs(4)
            let page = makePage(count: 4, playlist: playlist, coordinator: coordinator)
            withExtendedLifetime(coordinator) {
                for selection in [IndexSet(), IndexSet([1, 3])] {
                    page.table.selectRowIndexes(selection, byExtendingSelection: false)
                    let menu = page.collectionMenu()
                    #expect(menu.numberOfItems > 0)
                    #expect(page.table.selectedRowIndexes == selection)
                }
            }
        }
    }

    @Test func playlistHeaderActionTargetsAllSongsWithoutSelectingThem() throws {
        let coordinator = TrackTable.Coordinator()
        coordinator.rows = songs(4)
        coordinator.currentPlaylistID = "fixture"
        var removed: [String] = []
        coordinator.onRemoveFromPlaylist = { ids, _ in removed = ids }
        let page = makePage(count: 4, playlist: true, coordinator: coordinator)
        page.table.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)
        let menu = page.collectionMenu()
        let index = menu.indexOfItem(withTitle: coordinator.removeTitle)
        try #require(index >= 0)
        menu.performActionForItem(at: index)
        #expect(removed == coordinator.rows.map(\.id))
        #expect(page.table.selectedRowIndexes == IndexSet(integer: 2))
    }

    @Test func backgroundClicksClearSelectionWithoutCancelling() throws {
        for playlist in [false, true] {
            let page = makePage(count: 2, playlist: playlist)
            var cancelled = false
            page.onCancel = { cancelled = true }
            let table = page.table
            let below = table.convert(NSPoint(x: 300, y: table.bounds.maxY + 50), to: nil)
            let margin = table.convert(NSPoint(x: 1, y: table.rect(ofRow: 0).midY), to: nil)
            let header = page.header.convert(NSPoint(x: 2, y: 2), to: nil)
            for point in [below, margin, header] {
                let event = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: point,
                    modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                    eventNumber: 1, clickCount: 1, pressure: 1))
                let target = try #require(page.hitTest(point))
                table.selectAll(nil)
                #expect(table.numberOfSelectedRows == 2)
                target.mouseDown(with: event)
                #expect(table.selectedRowIndexes.isEmpty)
                target.mouseDown(with: event)
                #expect(!cancelled)
            }
        }
    }

    @Test func albumShowsAndHidesTheBarWithHysteresis() {
        let page = makePage()
        let threshold = page.header.actionsBottom
        #expect(threshold > 0)
        #expect(page.compactHeader.isHidden && !page.backButton.isHidden)
        scroll(page, to: threshold - 1)
        #expect(page.compactHeader.isHidden)
        scroll(page, to: threshold + 1)
        #expect(!page.compactHeader.isHidden && !page.backButton.isHidden, "one chevron in both layouts")
        #expect(page.compactHeader.frame.minY == inset)
        #expect(page.compactHeader.frame.height == CompactHeaderStyle.height)
        #expect(page.compactHeader.backButton.isHidden)
        scroll(page, to: threshold - CompactHeaderStyle.hysteresis / 2)
        #expect(!page.compactHeader.isHidden)
        scroll(page, to: 0)
        #expect(page.compactHeader.isHidden && !page.backButton.isHidden)
    }

    @Test func playlistColumnsStayAtTheSameHeightOncePinned() throws {
        let page = makePage(playlist: true)
        let columns = try #require(page.compactHeader.columns)
        let start = page.columnHeader.convert(page.columnHeader.bounds, to: page).minY
        scroll(page, to: 1000)
        #expect(!page.compactHeader.isHidden && page.columnHeader.isHidden)
        page.layoutSubtreeIfNeeded()
        let pinned = columns.convert(columns.bounds, to: page).minY
        #expect(pinned == inset + CompactHeaderStyle.height)
        #expect(pinned < start)
        #expect(page.compactHeader.backButton.isHidden && page.backButton.isHidden)
        scroll(page, to: 1500)
        #expect(columns.convert(columns.bounds, to: page).minY == pinned)
        scroll(page, to: 0)
        #expect(page.compactHeader.isHidden && !page.columnHeader.isHidden && page.backButton.isHidden)
    }

    @Test func shortPageAndEmptyPlaylistNeverShowTheBar() {
        for page in [makePage(count: 2), makePage(count: 0, playlist: true)] {
            scroll(page, to: 600)
            #expect(page.compactHeader.isHidden)
        }
    }

    @Test func revealedTrackIsNotCoveredByTheBar() {
        for playlist in [false, true] {
            let page = makePage(playlist: playlist)
            scroll(page, to: 2000)
            #expect(page.revealTrack("s10"))
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
            #expect(!page.compactHeader.isHidden)
            let row = page.table.convert(page.table.rect(ofRow: 10), to: page)
            #expect(row.minY >= page.compactHeader.frame.maxY - 0.001)
            #expect(row.maxY <= page.bounds.maxY)
        }
    }

    @Test func anotherPlaylistStartsFromTheTop() {
        let page = makePage(playlist: true)
        scroll(page, to: 1000)
        #expect(!page.compactHeader.isHidden)
        page.show(album("b", 60), image: nil, folder: nil, onPlay: { _, _ in })
        page.layoutSubtreeIfNeeded()
        #expect(page.compactHeader.isHidden && !page.columnHeader.isHidden)
        #expect(page.scroll.contentView.bounds.minY == -inset)
        #expect(page.compactHeader.title.stringValue == "Album b")
    }

    @Test func removedPageIsReleased() {
        weak var page: AlbumPageView?
        weak var bar: CompactPageHeaderView?
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 680))
        autoreleasepool {
            let made = makePage(playlist: true)
            host.addSubview(made)
            scroll(made, to: 1000)
            page = made
            bar = made.compactHeader
            made.removeFromSuperview()
        }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        #expect(page == nil)
        #expect(bar == nil)
        // A notification after the page is gone reaches nothing.
        NotificationCenter.default.post(name: NSView.boundsDidChangeNotification, object: nil)
    }
}
#endif
