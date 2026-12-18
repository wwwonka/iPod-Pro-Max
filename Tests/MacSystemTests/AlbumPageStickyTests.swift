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

    @Test func albumShowsAndHidesTheBarWithHysteresis() {
        let page = makePage()
        let threshold = page.header.actionsBottom
        #expect(threshold > 0)
        #expect(page.compactHeader.isHidden && !page.backButton.isHidden)
        scroll(page, to: threshold - 1)
        #expect(page.compactHeader.isHidden)
        scroll(page, to: threshold + 1)
        #expect(!page.compactHeader.isHidden && page.backButton.isHidden)
        #expect(page.compactHeader.frame.minY == inset)
        #expect(page.compactHeader.frame.height == CompactHeaderStyle.height)
        #expect(!page.compactHeader.backButton.isHidden)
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
