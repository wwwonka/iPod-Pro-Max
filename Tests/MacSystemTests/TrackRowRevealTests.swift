#if os(macOS)
import AppKit
import AppLogic
import MacTheme
import Testing
@testable import AppUI

@MainActor
@Suite(.serialized) struct TrackRowRevealTests {
    @MainActor private struct List {
        let window: NSWindow, scroll: TrackScrollView, table: MusicTrackTable, coordinator: TrackTable.Coordinator
        var clip: NSClipView { scroll.contentView }
        var step: CGFloat { table.rect(ofRow: 1).minY - table.rect(ofRow: 0).minY }

        /// Puts `part` of a row above the list's lower edge.
        func show(_ part: CGFloat, of row: Int) {
            let rect = table.rect(ofRow: row)
            clip.scroll(to: NSPoint(x: 0, y: rect.minY + rect.height * part - clip.bounds.height))
            scroll.reflectScrolledClipView(clip)
            window.layoutIfNeeded()
        }
        func animation(_ row: Int) -> CAAnimation? {
            table.rowView(atRow: row, makeIfNecessary: false)?.layer?.animation(forKey: "scrollReveal")
        }
        func enters(_ row: Int) -> Bool { animation(row) is CAAnimationGroup }
        func waits(_ row: Int) -> Bool { animation(row) is CABasicAnimation }
        var moving: [Int] { (0..<table.numberOfRows).filter { animation($0) != nil } }
    }

    private func songs(_ count: Int) -> [TrackRow] {
        (0..<count).map {
            TrackRow(id: "song-\($0)", title: "Song \($0)", artist: "Artist", album: "Album", number: "1", year: "2026", duration: "3:00",
                     path: "/fixture/\($0).mp3")
        }
    }

    private func list(_ rows: [TrackRow]) -> List {
        let table = MusicTrackTable(), coordinator = TrackTable.Coordinator()
        TrackTable.configure(table)
        coordinator.table = table
        table.coordinator = coordinator
        table.dataSource = coordinator
        table.delegate = coordinator
        let scroll = TrackScrollView(frame: NSRect(x: 0, y: 0, width: 800, height: 400))
        scroll.documentView = table
        scroll.contentView.postsBoundsChangedNotifications = true
        coordinator.scrolling = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main
        ) { [weak table] _ in MainActor.assumeIsolated { if let table { table.coordinator?.reveal.scrolled(table) } } }
        let window = NSWindow(contentRect: scroll.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = scroll
        window.layoutIfNeeded()
        coordinator.reconcile(rows, in: table, key: "songs", scope: "", columnsChanged: false)
        window.layoutIfNeeded()
        return List(window: window, scroll: scroll, table: table, coordinator: coordinator)
    }

    @Test func rowsWaitThenEnterOnceAndLeaveSelectionAlone() throws {
        let list = list(songs(200))
        #expect(list.moving.isEmpty, "Nothing moves on arrival")
        list.table.selectRowIndexes([2], byExtendingSelection: false)
        list.show(0.05, of: 30)
        #expect(list.waits(30) && list.enters(29))
        list.show(0.10, of: 30)
        #expect(list.waits(30))
        list.show(0.30, of: 30)
        #expect(list.enters(30))
        let view = try #require(list.table.rowView(atRow: 30, makeIfNecessary: false))
        #expect(view.alphaValue == 1 && view.layer?.opacity == 1, "Only animations hide a row")
        let group = try #require(list.animation(30) as? CAAnimationGroup)
        let rise = group.animations?.compactMap { $0 as? CABasicAnimation }.first { $0.keyPath == "transform.translation.y" }
        #expect((rise?.fromValue as? CGFloat) == CGFloat(RevealMotion.row.rise))
        let text = try #require((view.view(atColumn: titleColumn) as? NSView)?.layer?.animation(forKey: "scrollRevealText"))
        #expect(text.beginTime > group.beginTime)
        #expect(list.table.selectedRowIndexes == [2])

        list.show(1, of: 12)
        let before = list.animation(30)
        list.show(1, of: 30)
        #expect(list.animation(30) == nil || list.animation(30) === before, "Coming back doesn't replay")
    }

    @Test func sortFilterAndResizeKeepWhatShowsStill() {
        let rows = songs(200), list = list(rows)
        list.show(0.05, of: 40)
        #expect(list.waits(40))
        list.coordinator.reconcile(Array(rows.reversed()), in: list.table, key: "songs", scope: "", columnsChanged: false)
        list.window.layoutIfNeeded()
        #expect(list.moving.isEmpty)
        list.coordinator.reconcile(Array(rows.prefix(60)), in: list.table, key: "songs", scope: "", columnsChanged: false)
        list.window.layoutIfNeeded()
        #expect(list.moving.isEmpty)
        list.show(0.05, of: 50)
        #expect(list.waits(50))
        list.window.setContentSize(NSSize(width: 800, height: 500))
        list.window.layoutIfNeeded()
        #expect(!list.waits(50), "Uncovered by the resize")
    }

    @Test func aNewVisitPlaysAgain() {
        let rows = songs(200), list = list(rows)
        list.show(1, of: 30)
        #expect(list.enters(30))
        list.coordinator.suspend(in: list.scroll)
        list.show(1, of: 8)
        list.coordinator.reconcile(nil, in: list.table, key: "songs", scope: "", columnsChanged: false)
        list.window.layoutIfNeeded()
        #expect(list.moving.isEmpty)
        list.show(1, of: 30)
        #expect(list.enters(30))
    }

    @Test func reusedViewsAreCleanAndReduceMotionOnlyFades() throws {
        let row = RoundedTrackRowView(frame: NSRect(x: 0, y: 0, width: 300, height: 42)), cell = CenteredTrackCell()
        row.addSubview(cell)
        TrackRowReveal.play(row, reduceMotion: true)
        let group = try #require(row.layer?.animation(forKey: "scrollReveal") as? CAAnimationGroup)
        #expect(group.animations?.compactMap { ($0 as? CABasicAnimation)?.keyPath } == ["opacity"])
        #expect(group.duration == ViewTransitionTiming.reducedFade)
        #expect(cell.layer?.animationKeys()?.isEmpty == false)
        row.prepareForReuse()
        #expect(row.layer?.animationKeys() == nil && cell.layer?.animationKeys() == nil)
        // Cells are recycled apart from their row.
        TrackRowReveal.play(row, reduceMotion: false)
        cell.removeFromSuperview()
        cell.prepareForReuse()
        #expect(cell.layer?.animationKeys() == nil)
    }
}
#endif
