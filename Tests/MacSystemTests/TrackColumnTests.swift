#if os(macOS)
import AppKit
import AppLogic
import MacTheme
import Testing
@testable import AppUI

@MainActor
@Suite struct TrackColumnTests {
    @Test func onlySongListsHaveSectionControls() {
        #expect(TrackListKind.allCases.filter(\.showsListControls) == [.allSongs, .recentMusic, .favorites])
    }

    private final class DragHeader: NSTableHeaderView {
        var dragging = -1
        override var resizedColumn: Int { dragging }
    }

    @Test(arguments: [true, false], [0, 1])
    func autoSizeFitsDisplayedTitle(favorites: Bool, command: Int) throws {
        let (scroll, table, coordinator) = fixture(kind: .allSongs, favorites: favorites)
        let original = coordinator.columnWidths
        defer { coordinator.saveWidths(original) }
        var longest = song
        longest.title = "The Longest Song in the Collection"
        longest.isFavorite = true
        coordinator.rows = [song, longest]
        table.reloadData()
        scroll.tile()
        let header = try #require(table.headerView as? TranslucentHeaderView)
        header.menuColumn = table.tableColumns[titleColumn]
        let menu = NSMenu()
        menu.autoenablesItems = false
        coordinator.menuNeedsUpdate(menu)
        #expect(menu.items.count == 3 + trackColumns.filter { $0.sortKind != nil }.count)
        menu.performActionForItem(at: command)
        table.layoutSubtreeIfNeeded()
        let cell = try #require(table.view(atColumn: titleColumn, row: 1, makeIfNecessary: true) as? CenteredTrackCell)
        cell.layoutSubtreeIfNeeded()
        #expect((cell.label.stringValue == longest.title) == favorites)
        #expect(cell.label.frame.width >= cell.label.intrinsicContentSize.width)
        #expect(table.frame.width == scroll.contentView.bounds.width)
        #expect(coordinator.columnWidths != original)
    }

    @Test func liveMenuFollowsHeaderAndUpdatesItsArrow() throws {
        let (scroll, table, coordinator) = fixture(kind: .allSongs, favorites: true)
        let host = UnderToolbarHost(scroll)
        let controls = TrackControls(section: .init(scope: .page("songs"), text: "", onText: { _ in }),
                                     favoritesOnly: false, onFavorites: { _ in })
        coordinator.updateBar(in: host, kind: .allSongs, controls: controls)
        let header = try #require(table.headerView as? TranslucentHeaderView)
        var view = try #require(header.sectionControls)
        #expect(host.headerBar == nil)
        header.layoutSubtreeIfNeeded()
        #expect(header.frame.height == 49)
        #expect(view.frame.midY == 14 && view.frame.maxY <= 46 - TrackTableGeometry.headerHeight + TrackTableGeometry.headerTextTop, "the controls stay above the titles")
        view.openFilter()
        header.layoutSubtreeIfNeeded()
        #expect(view.isOpen && view.frame.midY == 14 && view.frame.maxY <= 46 - TrackTableGeometry.headerHeight + TrackTableGeometry.headerTextTop)
        coordinator.updateBar(in: host, kind: .ipod, controls: nil)
        #expect(header.frame.height == 31 && header.sectionControls == nil)
        coordinator.updateBar(in: host, kind: .allSongs, controls: controls)
        view = try #require(header.sectionControls)
        let title = table.tableColumns[titleColumn]
        coordinator.tableView(table, didClick: title)
        let items = try #require(view.menuButton.trackItems?().last?.children)
        #expect(items.filter(\.checked).map(\.title) == ["Title", "Ascending"])
        view.menuButton.onChoice(.descending)
        #expect(title.title == "Title ↓")
    }

    @Test func theFirstRowHasTheSameMarginAllAround() throws {
        let (scroll, table, coordinator) = fixture(kind: .allSongs, favorites: true)
        defer { withExtendedLifetime(coordinator) {} }
        scroll.tile()
        table.layoutSubtreeIfNeeded()
        let header = try #require(table.headerView)
        let plateBottom = header.convert(NSPoint(x: 0, y: header.bounds.height - TrackTableGeometry.underHeader), to: scroll).y
        #expect(table.convert(table.rect(ofRow: 0), to: scroll).minY - plateBottom == 8)
        #expect(TrackTableGeometry.cardMargin == 8 && TrackTableGeometry.cardLeading == 8 && TrackTableGeometry.cardTrailing - 1.5 == 8)
    }

    @Test func compactColumnsStayBoundedOnWideScreens() {
        let (scroll, table, coordinator) = fixture(kind: .allSongs, favorites: true)
        defer { withExtendedLifetime(coordinator) {} }
        let caps: [String: CGFloat] = ["number": 100, "year": 140, "time": 140, "dateAdded": 200]
        for column in table.tableColumns where caps[column.trackSpec?.id ?? ""] != nil {
            column.isHidden = false
        }
        scroll.setFrameSize(NSSize(width: 5000, height: 200))
        scroll.tile()
        for column in table.tableColumns {
            guard let id = column.trackSpec?.id, let cap = caps[id] else { continue }
            #expect(column.width <= cap)
        }
        #expect(table.frame.width == scroll.contentView.bounds.width)
    }

    @Test func resizeAndHeaderMenu() throws {
        let (scroll, table, coordinator) = fixture(kind: .allSongs, favorites: true)
        let header = try #require(table.headerView as? TranslucentHeaderView)
        let menu = NSMenu()
        menu.autoenablesItems = false
        for i in [syncColumn, titleColumn, favoriteColumn] {
            let column = table.tableColumns[i]
            header.menuColumn = column
            coordinator.menuNeedsUpdate(menu)
            #expect(menu.items.prefix(2).map(\.title) == ["Auto Size Column", "Auto Size All Columns"])
            #expect(menu.items[0].isEnabled == (i == titleColumn))
            #expect(column.resizingMask.contains(.userResizingMask) == (i == titleColumn || i == syncColumn))
            #expect(menu.items[1].isEnabled && menu.items[2].isSeparatorItem)
        }
        scroll.tile()
        let title = table.tableColumns[titleColumn]
        let artist = table.tableColumns[3]
        let before = artist.width
        let original = coordinator.columnWidths
        defer { coordinator.saveWidths(original) }
        let drag = DragHeader()
        table.headerView = drag
        drag.dragging = titleColumn
        title.width += 20
        drag.dragging = -1
        #expect(artist.width == before - 20)
        #expect(coordinator.columnWidths == original)
        scroll.finishResize()
        let saved = coordinator.columnWidths
        #expect(saved != original)
        let ratio = title.width / artist.width
        scroll.setFrameSize(NSSize(width: 1000, height: 200))
        scroll.tile()
        #expect(abs(title.width / artist.width - ratio) < 0.02)
        #expect(coordinator.columnWidths == saved)
        #expect(table.frame.width == scroll.contentView.bounds.width)
        let fitted = coordinator.tableView(table, sizeToFitWidthOfColumn: titleColumn)
        #expect(fitted == title.width && fitted >= 88)
        #expect(table.frame.width == scroll.contentView.bounds.width)
    }

    @Test func syncWidthRestoresCompensatesAndResets() throws {
        let (scroll, table, coordinator) = fixture(kind: .allSongs, favorites: true)
        let original = coordinator.columnWidths
        defer { coordinator.saveWidths(original) }
        coordinator.saveWidths(["sync": 24])
        scroll.tile()
        let sync = table.tableColumns[syncColumn]
        let title = table.tableColumns[titleColumn]
        #expect(sync.width == 24)
        let previous = title.width
        scroll.fit(table, resizing: sync, to: 32)
        scroll.finishResize()
        #expect(sync.width == 32)
        #expect(title.width == previous - 8)
        #expect(coordinator.columnWidths["sync"] == 32)
        scroll.setFrameSize(NSSize(width: 1000, height: 200))
        scroll.tile()
        #expect(sync.width == 32)
        let restored = fixture(kind: .allSongs, favorites: true)
        restored.0.tile()
        #expect(restored.1.tableColumns[syncColumn].width == 32)
        _ = coordinator.tableView(table, sizeToFitWidthOfColumn: syncColumn)
        #expect(sync.width == 16)
        #expect(coordinator.columnWidths["sync"] == 16)
        let cell = try #require(coordinator.tableView(table, viewFor: sync, row: 0) as? SyncTrackCell)
        cell.frame = NSRect(x: 0, y: 0, width: 32, height: 42)
        cell.layoutSubtreeIfNeeded()
        #expect(cell.checkbox.frame == cell.bounds)
        #expect(table.tableColumns[favoriteColumn].minWidth == table.tableColumns[favoriteColumn].maxWidth)
        #expect(table.headerView?.frame.height == 31)
    }

    private let song = TrackRow(id: UUID().uuidString, title: "Song", artist: "Artist", album: "Album",
                                number: "1", year: "2026", duration: "3:00", path: "/fixture/song.mp3")

    private func order(_ table: NSTableView) -> [String] { table.tableColumns.compactMap { $0.trackSpec?.id } }

    @Test func activatingAColumnPutsItLeftOfTheClickedHeader() throws {
        // A kind no other test uses: the order lives in the shared app model.
        let (_, table, coordinator) = fixture(kind: .audiobooks, favorites: true)
        AppModel.shared.appearance.didChange.observe(coordinator) { [weak coordinator] in coordinator?.appearanceChanged() }
        let header = try #require(table.headerView as? TranslucentHeaderView)
        func activate(_ id: String, on clicked: String?) throws {
            AppModel.shared.appearance.setColumn(id, hidden: true, for: .audiobooks)
            header.menuColumn = table.tableColumns.first { $0.trackSpec?.id == clicked }
            let menu = NSMenu()
            menu.autoenablesItems = false
            coordinator.menuNeedsUpdate(menu)
            menu.performActionForItem(at: try #require(menu.items.firstIndex { $0.representedObject as? String == id }))
            #expect(table.tableColumns.first { $0.trackSpec?.id == id }?.isHidden == false)
        }
        try activate("year", on: "artist")
        #expect(order(table) == ["sync", "number", "title", "year", "artist", "album", "time", "dateAdded",
                                 "albumArtist", "genre", "composer", "discNumber", "rating",
                                 "comment", "grouping", "bpm", "bitrate", "size", "kind", "dateModified",
                                 "trackCount", "discCount", "compilation", "lyrics", "section",
                                 "status", "favorite"])
        try activate("year", on: "sync")
        #expect(order(table).prefix(2) == ["sync", "year"])
        try activate("year", on: "favorite")
        #expect(order(table).suffix(3) == ["year", "status", "favorite"])
        try activate("number", on: nil)
        #expect(order(table).suffix(4) == ["year", "number", "status", "favorite"])
    }

    @Test func optionalColumnsAppearFromTheMenuAndSort() async throws {
        // A kind no other test uses: the choices live in the shared app model.
        let (scroll, table, coordinator) = fixture(kind: .videos, favorites: true)
        AppModel.shared.appearance.didChange.observe(coordinator) { [weak coordinator] in coordinator?.appearanceChanged() }
        func column(_ id: String) throws -> NSTableColumn { try #require(table.tableColumns.first { $0.trackSpec?.id == id }) }
        let optional = trackColumns.filter(\.optional)
        var two = song, ten = song, none = song
        two.id = "two"; two.discNumber = 2; two.rating = 5; two.genre = "Rock"
        ten.id = "ten"; ten.discNumber = 10; ten.rating = 1; ten.genre = "Jazz"
        none.id = "none"
        coordinator.setRows([ten, two, none], in: table)
        let header = try #require(table.headerView as? TranslucentHeaderView)
        let menu = NSMenu()
        menu.autoenablesItems = false
        for spec in optional {
            #expect(try column(spec.id).isHidden)
            header.menuColumn = try column("time")
            coordinator.menuNeedsUpdate(menu)
            let item = try #require(menu.items.firstIndex { $0.representedObject as? String == spec.id })
            #expect(menu.items[item].state == .off && menu.items[item].title == spec.menuTitle)
            menu.performActionForItem(at: item)
            #expect(try !column(spec.id).isHidden)
        }
        let start = try #require(order(table).firstIndex(of: "time")) - optional.count
        #expect(Array(order(table)[start...].prefix(optional.count)) == optional.map(\.id), "Each lands left of the clicked header")
        scroll.tile()
        #expect(table.frame.width == scroll.contentView.bounds.width)

        func text(_ id: String, _ row: Int) throws -> String {
            try #require(coordinator.tableView(table, viewFor: column(id), row: row) as? CenteredTrackCell).label.stringValue
        }
        #expect(try text("rating", 1) == "★★★★★" && text("discNumber", 0) == "10" && text("genre", 1) == "Rock")
        #expect(try optional.allSatisfy { try text($0.id, 2).isEmpty })
        for (id, sorted) in [("discNumber", ["none", "two", "ten"]), ("rating", ["none", "ten", "two"]), ("genre", ["none", "ten", "two"])] {
            coordinator.tableView(table, didClick: try column(id))
            for _ in 0..<200 where coordinator.rows.map(\.id) != sorted { try await Task.sleep(nanoseconds: 5_000_000) }
            #expect(coordinator.rows.map(\.id) == sorted, "\(id)")
        }
    }

    @Test func podcastsAndIPodDoNotOfferOptionalColumns() throws {
        let optional = trackColumns.filter(\.optional).map(\.id)
        for kind in [TrackListKind.podcasts, .recentPodcasts, .ipod] {
            let (_, table, coordinator) = fixture(kind: kind, favorites: true)
            AppModel.shared.appearance.didChange.observe(coordinator) { [weak coordinator] in coordinator?.appearanceChanged() }
            for id in optional {
                #expect(table.tableColumns.first { $0.trackSpec?.id == id }?.isHidden == true)
            }
            let header = try #require(table.headerView as? TranslucentHeaderView)
            header.menuColumn = table.tableColumns[titleColumn]
            let menu = NSMenu()
            menu.autoenablesItems = false
            coordinator.menuNeedsUpdate(menu)
            let ids = menu.items.compactMap { $0.representedObject as? String }
            #expect(ids == trackColumns.filter { $0.sortKind != nil && !$0.optional }.map(\.id))
            #expect(ids.allSatisfy { !optional.contains($0) })
        }
    }

    @Test func newColumnsShowFormattedValuesAndSortByType() async throws {
        // A kind no other test uses: the choices live in the shared app model.
        let (scroll, table, coordinator) = fixture(kind: .recentMusic, favorites: true)
        AppModel.shared.appearance.didChange.observe(coordinator) { [weak coordinator] in coordinator?.appearanceChanged() }
        func column(_ id: String) throws -> NSTableColumn { try #require(table.tableColumns.first { $0.trackSpec?.id == id }) }
        for id in ["comment", "grouping", "bpm", "bitrate", "size", "kind", "dateModified",
                   "trackCount", "discCount", "compilation", "lyrics", "section"] {
            AppModel.shared.appearance.setColumn(id, hidden: false, for: .recentMusic)
        }
        let first = Date(timeIntervalSince1970: 1_700_000_000)
        let second = first.addingTimeInterval(3 * 86_400)
        let earlier = first.addingTimeInterval(-5 * 86_400)
        var older = song, newer = song, none = song
        older.id = "older"; older.comment = "Alpha"; older.grouping = "G1"; older.bpm = 90; older.bitrate = 128
        older.fileSize = 10_000_000; older.fileExtension = "mp3"; older.isLossless = false
        older.dateAdded = second; older.dateModified = first
        older.trackCount = 12; older.discCount = 2; older.compilation = true
        older.lyricsPresent = true; older.section = "Classical"
        newer.id = "newer"; newer.comment = "Beta"; newer.grouping = "G2"; newer.bpm = 120; newer.bitrate = 320
        newer.fileSize = 2_000_000; newer.fileExtension = "flac"; newer.isLossless = true
        newer.dateAdded = earlier; newer.dateModified = second
        newer.trackCount = 8; newer.discCount = 1; newer.compilation = false
        newer.lyricsPresent = false; newer.section = "Pop"
        none.id = "none"
        coordinator.setRows([older, newer, none], in: table)
        scroll.tile()
        #expect(table.frame.width == scroll.contentView.bounds.width)
        func text(_ id: String, _ row: Int) throws -> String {
            try #require(coordinator.tableView(table, viewFor: column(id), row: row) as? CenteredTrackCell).label.stringValue
        }
        func day(_ date: Date) -> String {
            let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
            return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
        }
        #expect(try text("comment", 0) == "Alpha" && text("comment", 1) == "Beta" && text("comment", 2).isEmpty)
        #expect(try text("grouping", 0) == "G1" && text("grouping", 1) == "G2" && text("grouping", 2).isEmpty)
        #expect(try text("bpm", 0) == "90" && text("bpm", 1) == "120" && text("bpm", 2).isEmpty)
        #expect(try text("bitrate", 0) == "128 kbps" && text("bitrate", 1) == "320 kbps" && text("bitrate", 2).isEmpty)
        let big = ByteCountFormatter.string(fromByteCount: 10_000_000, countStyle: .file)
        let small = ByteCountFormatter.string(fromByteCount: 2_000_000, countStyle: .file)
        #expect(try text("size", 0) == big && text("size", 1) == small && text("size", 2).isEmpty)
        #expect(try text("kind", 0) == "MP3" && text("kind", 1) == "FLAC (Lossless)" && text("kind", 2).isEmpty)
        #expect(try text("dateModified", 0) == day(first) && text("dateModified", 1) == day(second) && text("dateModified", 2).isEmpty)
        #expect(try text("trackCount", 0) == "12" && text("trackCount", 1) == "8" && text("trackCount", 2).isEmpty)
        #expect(try text("discCount", 0) == "2" && text("discCount", 1) == "1" && text("discCount", 2).isEmpty)
        #expect(try text("compilation", 0) == "Yes" && text("compilation", 1).isEmpty && text("compilation", 2).isEmpty)
        #expect(try text("lyrics", 0) == "Yes" && text("lyrics", 1).isEmpty && text("lyrics", 2).isEmpty)
        #expect(try text("section", 0) == "Classical" && text("section", 1) == "Pop" && text("section", 2).isEmpty)
        for (id, ascending, descending) in [
            ("comment", ["none", "older", "newer"], ["newer", "older", "none"]),
            ("grouping", ["none", "older", "newer"], ["newer", "older", "none"]),
            ("bpm", ["none", "older", "newer"], ["newer", "older", "none"]),
            ("bitrate", ["none", "older", "newer"], ["newer", "older", "none"]),
            ("size", ["none", "newer", "older"], ["older", "newer", "none"]),
            ("kind", ["none", "newer", "older"], ["older", "newer", "none"]),
            ("dateModified", ["none", "older", "newer"], ["newer", "older", "none"]),
            ("trackCount", ["none", "newer", "older"], ["older", "newer", "none"]),
            ("discCount", ["none", "newer", "older"], ["older", "newer", "none"]),
            ("section", ["none", "older", "newer"], ["newer", "older", "none"])
        ] {
            coordinator.tableView(table, didClick: try column(id))
            for _ in 0..<200 where coordinator.rows.map(\.id) != ascending { try await Task.sleep(nanoseconds: 5_000_000) }
            #expect(coordinator.rows.map(\.id) == ascending, "\(id) ascending")
            coordinator.tableView(table, didClick: try column(id))
            for _ in 0..<200 where coordinator.rows.map(\.id) != descending { try await Task.sleep(nanoseconds: 5_000_000) }
            #expect(coordinator.rows.map(\.id) == descending, "\(id) descending")
        }
    }

    @Test func draggingAHeaderMovesSavesOnceAndEscapeCancels() throws {
        let (scroll, table, coordinator) = fixture(kind: .tvShows, favorites: true)
        AppModel.shared.appearance.didChange.observe(coordinator) { [weak coordinator] in coordinator?.appearanceChanged() }
        let window = NSWindow(contentRect: scroll.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = scroll
        scroll.tile()
        window.layoutIfNeeded()
        let header = try #require(table.headerView as? TranslucentHeaderView)
        var changes = 0
        let observation = AppModel.shared.appearance.didChange.observe { changes += 1 }
        defer { withExtendedLifetime(observation) {} }
        func x(_ id: String) -> CGFloat { header.headerRect(ofColumn: order(table).firstIndex(of: id)!).midX }
        func mouse(_ type: NSEvent.EventType, _ x: CGFloat) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: header.convert(NSPoint(x: x, y: 15), to: nil), modifierFlags: [], timestamp: 0,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        let escape = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                                   context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        func press(_ id: String, then events: [NSEvent]) {
            var events = events[...]
            TrackColumnDragMac(at: NSPoint(x: x(id), y: 15), in: header)?.track(from: mouse(.leftMouseDown, x(id))) { events.popFirst() }
            #expect(events.isEmpty)
        }
        let start = order(table), widths = table.tableColumns.map(\.width)
        let title = table.tableColumns[titleColumn]

        press("title", then: [mouse(.leftMouseDragged, x("title") + 3), mouse(.leftMouseUp, x("title") + 3)])
        #expect(title.title == "Title ↑" && order(table) == start && changes == 0, "Under the threshold it is a click")
        press("title", then: [mouse(.leftMouseDragged, x("time")), escape, mouse(.leftMouseDragged, x("time")), mouse(.leftMouseUp, x("time"))])
        #expect(title.title == "Title ↑" && order(table) == start && changes == 0)
        #expect(table.tableColumns.map(\.width) == widths)

        press("title", then: [mouse(.leftMouseDragged, x("title") + 30), mouse(.leftMouseDragged, x("time") + 90), mouse(.leftMouseUp, x("time") + 90)])
        #expect(changes == 1)
        #expect(order(table) == ["sync", "number", "artist", "album", "year", "time", "dateAdded",
                                 "albumArtist", "genre", "composer", "discNumber", "rating",
                                 "comment", "grouping", "bpm", "bitrate", "size", "kind", "dateModified",
                                 "trackCount", "discCount", "compilation", "lyrics", "section",
                                 "title", "status", "favorite"])
        #expect(title.title == "Title ↑" && header.columnDrag == nil)
        #expect(abs(title.width - widths[titleColumn]) <= 1)
        #expect(table.frame.width == scroll.contentView.bounds.width)

        // Titles and cells carry the same shift while dragging.
        let drag = try #require(TrackColumnDragMac(at: NSPoint(x: x("title"), y: 15), in: header))
        drag.move(by: -40)
        let cell = try #require(table.view(atColumn: order(table).firstIndex(of: "title")!, row: 0, makeIfNecessary: false))
        let shifts = [cell, try #require(header.titleView(of: title))].map {
            ($0.layer?.animation(forKey: "columnDrag") as? CABasicAnimation)?.toValue as? CGFloat
        }
        #expect(shifts == [-40, -40])
        drag.cancel()
        #expect(cell.alphaValue == 1 && changes == 1)
        #expect(TrackColumnDragMac(at: NSPoint(x: header.headerRect(ofColumn: order(table).firstIndex(of: "title")!).minX + 2, y: 15), in: header) == nil,
                "A divider still resizes")
        #expect(TrackColumnDragMac(at: NSPoint(x: x("favorite"), y: 15), in: header) == nil)
    }

    @Test func aDropNeverReplaysTheMove() throws {
        // A kind no other test uses: the order lives in the shared app model.
        let (scroll, table, coordinator) = fixture(kind: .recentPodcasts, favorites: true)
        AppModel.shared.appearance.didChange.observe(coordinator) { [weak coordinator] in coordinator?.appearanceChanged() }
        let window = NSWindow(contentRect: scroll.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = scroll
        scroll.tile()
        window.layoutIfNeeded()
        window.displayIfNeeded()
        let header = try #require(table.headerView as? TranslucentHeaderView)
        func index(_ id: String) -> Int { order(table).firstIndex(of: id)! }
        func views(_ id: String) throws -> [NSView] {
            [try #require(header.titleView(of: table.tableColumns[index(id)])),
             try #require(table.view(atColumn: index(id), row: 0, makeIfNecessary: true))]
        }
        let title = header.headerRect(ofColumn: index("title")), album = header.headerRect(ofColumn: index("album"))
        _ = try views("title") + views("album")
        let drag = try #require(TrackColumnDragMac(at: NSPoint(x: title.midX, y: 15), in: header))
        let moved = album.width - 20
        drag.move(by: moved)
        drag.drop()
        #expect(index("album") < index("title"))
        let left = title.minX + moved - header.headerRect(ofColumn: index("title")).minX
        for view in try views("title") + views("album") {
            let layer = try #require(view.layer)
            #expect(Set(layer.animationKeys() ?? []).isSubset(of: ["columnDrag"]), "Nothing but the last points to the column's place")
            #expect(view.alphaValue == 1)
        }
        for view in try views("title") where !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let slide = try #require(view.layer?.animation(forKey: "columnDrag") as? CABasicAnimation)
            #expect(slide.fromValue as? CGFloat == left && slide.toValue as? CGFloat == 0, "From where it was released")
        }
    }

    @Test func edgesAndHeader() throws {
        let table = MusicTrackTable()
        let coordinator = TrackTable.Coordinator()
        coordinator.table = table
        coordinator.showsFavorites = true
        coordinator.rows = [song]
        for index in trackColumns.indices {
            table.addTableColumn(NSTableColumn(identifier: .init(String(index))))
        }
        coordinator.applyColumns()
        let shown = table.tableColumns.filter { !$0.isHidden }
        #expect(shown.first === table.tableColumns[0])
        #expect(shown.last === table.tableColumns[trackColumns.count - 1])
        #expect(trackColumns[syncColumn].width == trackColumns[favoriteColumn].width)
        #expect(trackColumns[favoriteColumn].width < 18)
        let sync = try #require(coordinator.tableView(table, viewFor: shown.first, row: 0) as? SyncTrackCell)
        #expect(!sync.checkbox.isHidden && sync.checkbox.isEnabled)
        let title = NSRect(x: 22, y: 0, width: 200, height: 49)
        let first = shown.first === table.tableColumns[titleColumn]
        #expect(TranslucentHeaderView.divider(in: title, plate: 46, firstVisible: first)?.minX == title.minX)
        #expect(TranslucentHeaderView.divider(in: title, plate: 46, firstVisible: true) == nil)
        let divider = try #require(TranslucentHeaderView.divider(in: title, plate: 46, firstVisible: false))
        #expect(divider.height == 23 && divider.maxY == 46)
        let gradient = try #require(FadedRule.header(color: .black))
        #expect(gradient.interpolatedColor(atLocation: 0).alphaComponent == 0)
        #expect(gradient.interpolatedColor(atLocation: 1).alphaComponent == 1)
        let colors = FadedRule.colors(dark: false)
        #expect(colors.first?.alphaComponent == 0 && colors.last?.alphaComponent == 0)
        #expect(colors[1].alphaComponent > 0)
    }

    private func fixture(kind: TrackListKind, favorites: Bool) -> (TrackScrollView, MusicTrackTable, TrackTable.Coordinator) {
        let table = MusicTrackTable()
        TrackTable.configure(table)
        let coordinator = TrackTable.Coordinator()
        coordinator.table = table
        coordinator.listKind = kind
        coordinator.showsFavorites = favorites
        coordinator.rows = [song]
        table.coordinator = coordinator
        table.dataSource = coordinator
        table.delegate = coordinator
        coordinator.applyColumns()
        let scroll = TrackScrollView(frame: NSRect(x: 0, y: 0, width: 800, height: 200))
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        table.reloadData()
        return (scroll, table, coordinator)
    }

    @Test(arguments: [TrackListKind.allSongs, .ipod], [true, false])
    func geometry(kind: TrackListKind, favorites: Bool) throws {
        let (scroll, table, coordinator) = fixture(kind: kind, favorites: favorites)
        defer { withExtendedLifetime(coordinator) {} }
        for style in [NSScroller.Style.overlay, .legacy] {
            scroll.scrollerStyle = style
            for width in [800, 241, 1201, 497] {
                scroll.setFrameSize(NSSize(width: width, height: 200))
                scroll.tile()
                table.layoutSubtreeIfNeeded()
                #expect(table.frame.width <= scroll.contentView.bounds.width)
                let row = try #require(table.rowView(atRow: 0, makeIfNecessary: true))
                row.layoutSubtreeIfNeeded()
                let card = try #require(row.subviews.compactMap { $0 as? SongCard }.first).cardRect
                let title = try #require(table.headerView?.headerRect(ofColumn: titleColumn))
                let cell = try #require(table.view(atColumn: titleColumn, row: 0, makeIfNecessary: true) as? CenteredTrackCell)
                cell.layoutSubtreeIfNeeded()
                let lead = try #require(cell.lead)
                #expect(lead.frame.minX >= 0)
                #expect(lead.convert(lead.bounds, to: table).minX == title.minX + 6)
                if kind.supportsSyncSelection {
                    #expect(title.minX - card.minX == 27)
                    if favorites {
                        let sync = try #require(table.view(atColumn: syncColumn, row: 0, makeIfNecessary: true) as? SyncTrackCell)
                        let fav = try #require(table.view(atColumn: favoriteColumn, row: 0, makeIfNecessary: true) as? FavoriteTrackCell)
                        let left = sync.convert(sync.checkbox.frame, to: row).minX - card.minX
                        let right = card.maxX - fav.convert(fav.favorite.frame, to: row).maxX
                        #expect(left == 8 && right == left)
                    }
                }
            }
        }
    }

    @Test func tableFavoriteFollowsRowAndReuse() throws {
        let table = MusicTrackTable()
        let coordinator = TrackTable.Coordinator()
        coordinator.showsFavorites = true
        coordinator.rows = [song]
        let column = NSTableColumn(identifier: .init(String(favoriteColumn)))
        let cell = try #require(coordinator.tableView(table, viewFor: column, row: 0) as? FavoriteTrackCell)
        let row = RoundedTrackRowView()
        row.addSubview(cell)
        #expect(cell.favorite.isHidden)
        row.isHovered = true
        #expect(!cell.favorite.isHidden)
        row.isSelected = true
        row.isHovered = false
        #expect(!cell.favorite.isHidden)
        row.isSelected = false
        #expect(cell.favorite.isHidden)
        cell.favorite.show(true) {}
        #expect(!cell.favorite.isHidden)
        cell.favorite.clear()
        row.isHovered = true
        #expect(cell.favorite.isHidden)
    }

    @Test func collectionFavorites() {
        let artist = ArtistSongCell()
        artist.favorite.show(false) {}
        #expect(artist.favorite.isHidden)
        artist.hovered = true
        #expect(!artist.favorite.isHidden)
        artist.hovered = false
        artist.selected = true
        #expect(!artist.favorite.isHidden)
        artist.selected = false
        artist.favorite.show(true) {}
        #expect(!artist.favorite.isHidden)
        for playlist in [false, true] {
            let cell = SongCell(frame: NSRect(x: 0, y: 0, width: 800, height: 44))
            cell.playlistMode = playlist
            cell.show(song, favorite: false)
            cell.layoutSubtreeIfNeeded()
            #expect(cell.favorite.frame.midX < cell.lead.frame.midX)
            #expect(cell.favorite.isHidden)
            cell.hovered = true
            #expect(!cell.favorite.isHidden)
            cell.hovered = false
            cell.selected = true
            #expect(!cell.favorite.isHidden)
            cell.selected = false
            #expect(cell.favorite.isHidden)
            cell.show(song, favorite: true)
            #expect(!cell.favorite.isHidden)
        }
    }

    @Test func collectionDownloadButton() throws {
        let header = AlbumPageHeaderView()
        header.refreshDownload(.offered)
        let button = try #require(header.subviews.compactMap { $0 as? CircleButton }.first {
            $0.subviews.contains { $0 is DownloadGlyph }
        })
        #expect(!button.isHidden && button.isEnabled)
        button.fill = .systemPink
        header.refreshDownload(.downloaded)
        #expect(!button.isHidden && !button.isEnabled)
        #expect(button.toolTip == "Downloaded")
        button.updateLayer()
        #expect(button.layer?.shadowOpacity == 0)
        #expect((button.layer?.backgroundColor?.alpha ?? 1) < 0.1)
        let glyph = try #require(button.subviews.compactMap { $0 as? DownloadGlyph }.first)
        #expect(!glyph.isOnColor)
        button.highlight(true)
        #expect(button.layer?.animation(forKey: "press") == nil)
        header.refreshDownload(nil)
        #expect(button.isHidden)
        header.refreshDownload(.offered)
        #expect(button.isEnabled)
        button.updateLayer()
        #expect(glyph.isOnColor)
        #expect(button.layer?.backgroundColor?.alpha == 1)
    }
}
#endif
