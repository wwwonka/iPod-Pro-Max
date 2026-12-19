#if os(macOS)
import AppKit
import AppLogic
import MacTheme
import Testing
@testable import AppUI

@MainActor
@Suite(.serialized) struct TrackRowRevealTests {
    private final class Clock { var time = 0.0 }

    @MainActor private struct List {
        let clock: Clock
        let window: NSWindow, scroll: TrackScrollView, table: MusicTrackTable, coordinator: TrackTable.Coordinator
        var clip: NSClipView { scroll.contentView }
        var step: CGFloat { table.rect(ofRow: 1).minY - table.rect(ofRow: 0).minY }

        /// Reaches a row step by step, at `speed` viewports per second, with the test's own clock.
        func glide(to row: Int, speed: Double = 0.5, each: () -> Void = {}) {
            let end = table.rect(ofRow: row).maxY - clip.bounds.height, step = clip.bounds.height * CGFloat(speed) / 60
            while clip.bounds.minY < end {
                clock.time += 1.0 / 60
                clip.scroll(to: NSPoint(x: 0, y: min(end, clip.bounds.minY + step)))
                window.layoutIfNeeded()
                each()
            }
        }
        /// Puts `part` of a row above the list's lower edge.
        func show(_ part: CGFloat, of row: Int) {
            let rect = table.rect(ofRow: row)
            clock.time += 1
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
        let table = MusicTrackTable(), coordinator = TrackTable.Coordinator(), clock = Clock()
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
        ) { [weak table] _ in MainActor.assumeIsolated { if let table { table.coordinator?.reveal.scrolled(table, at: clock.time) } } }
        let window = NSWindow(contentRect: scroll.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = scroll
        window.layoutIfNeeded()
        coordinator.reconcile(rows, in: table, key: "songs", scope: "", columnsChanged: false)
        window.layoutIfNeeded()
        return List(clock: clock, window: window, scroll: scroll, table: table, coordinator: coordinator)
    }

    @Test func rowsWaitThenEnterOnceAndLeaveSelectionAlone() throws {
        let list = list(songs(200))
        #expect(list.moving.isEmpty, "Nothing moves on arrival")
        list.table.selectRowIndexes([2], byExtendingSelection: false)
        list.glide(to: 29)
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
        #expect((rise?.fromValue as? CGFloat) == CGFloat(RevealMotion.scroll.rise))
        let text = try #require((view.view(atColumn: titleColumn) as? NSView)?.layer?.animation(forKey: "scrollRevealText"))
        #expect(text.beginTime > group.beginTime)
        #expect(list.table.selectedRowIndexes == [2])

        list.show(1, of: 12)
        let before = list.animation(30)
        list.show(1, of: 30)
        #expect(list.animation(30) == nil || list.animation(30) === before, "Coming back doesn't replay")
    }

    /// In real time: Core Animation plays the entrances on its own clock.
    @Test func aFastListStaysReadableAboveItsLowestThird() throws {
        let list = list(songs(400)), height = list.clip.bounds.height
        for speed in [3.0, 12] {
            var entered: Set<Int> = []
            // The first event after a pause tells little of the speed.
            let steady = list.table.rows(in: list.clip.bounds).upperBound + (speed > 0 && speed < 1 ? 2 : 8)
            list.clock.time = CACurrentMediaTime()
            let end = list.clip.bounds.minY + height * 3
            while list.clip.bounds.minY < end {
                RunLoop.main.run(until: Date().addingTimeInterval(1.0 / 60))
                let now = CACurrentMediaTime(), elapsed = now - list.clock.time
                list.clock.time = now
                list.clip.scroll(to: NSPoint(x: 0, y: list.clip.bounds.minY + height * CGFloat(speed * elapsed)))
                list.window.layoutIfNeeded()
                for row in list.moving {
                    let rect = list.table.rect(ofRow: row)
                    guard rect.intersects(list.clip.bounds), list.enters(row), let animation = list.animation(row),
                          animation.beginTime + animation.duration > CACurrentMediaTime() else { continue }
                    #expect(rect.minY >= list.clip.bounds.maxY - height / 3 - 1)
                    guard row > steady else { continue }
                    entered.insert(row)
                    #expect(animation.duration < RevealMotion.scroll.card.duration)
                }
            }
            #expect(speed == 3 ? entered.count > 10 : entered.isEmpty)
        }
        list.show(0.05, of: 300)
        #expect(list.waits(300))
        list.coordinator.reveal.rested(list.table)
        #expect(list.enters(300), "Nothing stays hidden at rest")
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
        list.glide(to: 30)
        #expect(list.enters(30))
        list.coordinator.suspend(in: list.scroll)
        list.show(1, of: 8)
        list.coordinator.reconcile(nil, in: list.table, key: "songs", scope: "", columnsChanged: false)
        list.window.layoutIfNeeded()
        #expect(list.moving.isEmpty)
        list.glide(to: 30)
        #expect(list.enters(30))
    }

    @Test func onlyAColumnJustAddedRevealsItself() throws {
        // A kind no other test uses: the order lives in the shared app model.
        let list = list(songs(40)), table = list.table, coordinator = list.coordinator, kind = TrackListKind.videos
        let appearance = AppModel.shared.appearance
        coordinator.listKind = kind
        appearance.setColumn("year", hidden: true, for: kind)
        coordinator.applyColumns()
        appearance.didChange.observe(coordinator) { [weak coordinator] in coordinator?.appearanceChanged() }
        table.selectRowIndexes([1], byExtendingSelection: false)
        list.window.layoutIfNeeded()
        let header = try #require(table.headerView as? TranslucentHeaderView)

        func index(_ id: String) -> Int { table.tableColumns.firstIndex { $0.trackSpec?.id == id }! }
        /// The title, then the cells.
        func views(_ id: String) -> [NSView] {
            [header.titleView(of: table.tableColumns[index(id)])].compactMap { $0 }
                + (0..<5).compactMap { table.view(atColumn: index(id), row: $0, makeIfNecessary: false) }
        }
        func moving() -> Set<String> {
            Set(table.tableColumns.filter { !$0.isHidden }.compactMap { $0.trackSpec?.id }.filter { id in
                views(id).contains { $0.layer?.animation(forKey: "scrollReveal") != nil }
            })
        }
        func still() { for id in ["year", "artist"] { views(id).forEach { RevealMac.stop($0.layer) } } }
        func choose(_ id: String) throws {
            header.menuColumn = table.tableColumns[index("artist")]
            let menu = NSMenu()
            menu.autoenablesItems = false
            coordinator.menuNeedsUpdate(menu)
            menu.performActionForItem(at: try #require(menu.items.firstIndex { $0.representedObject as? String == id }))
        }

        for _ in 0..<2 {
            try choose("year")
            #expect(moving() == ["year"], "Each time it is added, and alone")
            let groups = views("year").compactMap { $0.layer?.animation(forKey: "scrollReveal") as? CAAnimationGroup }
            #expect(groups.count == 6)
            #expect(Set(groups.map { ($0.animations?.last as? CABasicAnimation)?.fromValue as? CGFloat }).count == 1)
            let starts = groups.map(\.beginTime)
            #expect(starts.max()! - starts.min()! < 0.01, "The title and its cells move as one")
            let lefts = views("year").map { $0.convert($0.bounds, to: nil).minX }
            let usual = views("artist").map { $0.convert($0.bounds, to: nil).minX }
            #expect(zip(lefts, usual).allSatisfy { abs(($0 - lefts[0]) - ($1 - usual[0])) < 1 }, "Cells sit under their title as elsewhere")
            #expect((views("year") + views("artist")).allSatisfy { $0.layer?.animation(forKey: "position") == nil }, "At once")
            #expect(table.selectedRowIndexes == [1])
            still()
            coordinator.reloadTitleCells()
            coordinator.appearanceChanged()
            coordinator.reconcile(songs(39), in: table, key: "songs", scope: "", columnsChanged: true)
            appearance.insertColumn("year", before: "album", for: kind)
            list.window.layoutIfNeeded()
            #expect(moving().isEmpty, "Not on a refresh, a filter or a move")
            try choose("year")
            #expect(table.tableColumns[index("year")].isHidden && moving().isEmpty)
        }
    }

    @Test func onlyANewPinRevealsItself() throws {
        let model = MediaRailModel(railItems: [.music, .videos, .notes], hiddenItems: [], saveOrder: { _ in }, saveHidden: { _ in })
        let rail = MediaRailView(frame: NSRect(x: 0, y: 0, width: 44, height: 700), model: model)
        let window = NSWindow(contentRect: rail.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = rail
        window.layoutIfNeeded()
        func buttons() -> [RailButton] { rail.subviews.compactMap { $0 as? RailButton }.filter { $0.item != nil } }
        func moving() -> [SidebarItem] { buttons().filter { $0.layer?.animation(forKey: "scrollReveal") != nil }.compactMap(\.item) }
        #expect(moving().isEmpty, "Restored pins are simply there")
        rail.setPinned(.games, true)
        #expect(moving() == [.games])
        let games = try #require(buttons().first { $0.item == .games }), notes = try #require(buttons().first { $0.item == .notes })
        #expect(notes.frame.minY - games.frame.minY == MediaRailMetrics.pitch && games.alphaValue == 1)
        #expect(games.accessibilityLabel() == SidebarItem.games.railName)
        RevealMac.stop(games.layer)
        rail.setPinned(.games, true)
        rail.show(.music)
        rail.needsLayout = true
        window.layoutIfNeeded()
        #expect(moving().isEmpty)
        rail.setPinned(.games, false)
        rail.setPinned(.games, true)
        #expect(moving() == [.games], "Each time it is pinned")
        RevealMac.play(on: notes, reduceMotion: true)
        let fade = try #require(notes.layer?.animation(forKey: "scrollReveal") as? CAAnimationGroup)
        #expect(fade.animations?.count == 1 && fade.duration == ViewTransitionTiming.reducedFade)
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
