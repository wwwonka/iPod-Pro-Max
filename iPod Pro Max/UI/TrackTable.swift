import iPodKit
import MediaKit
import SwiftCrossUI
import Foundation

// SwiftCrossUI's `Table` builds a widget per cell and lays every row out on each update: 5,000
// songs meant 30,000 views and seconds per sidebar click. On macOS the tracks go in a plain
// NSTableView instead, which only makes the visible rows and reuses them while scrolling.

/// A column of every list view. Which ones show is one choice for the whole app
/// (`ListAppearance.hiddenColumns`), made from the header's contextual menu.
struct TrackColumn {
    var id: String
    var title: String
    /// In points for fixed columns, and a share of the remaining width when below 1.
    var width: Double
    var value: KeyPath<TrackRow, String>
    /// Always shown, so a list can never end up without a column.
    var locked = false
    /// The name in the header's menu, when the header itself is too short to read alone.
    var menuTitle: String { id == "number" ? "Track Number" : title }
}

let trackColumns: [TrackColumn] = [
    TrackColumn(id: "favorite", title: "", width: 18, value: \.title, locked: true),
    TrackColumn(id: "number", title: "#", width: 36, value: \.number),
    TrackColumn(id: "title", title: "Title", width: 0.4, value: \.title, locked: true),
    TrackColumn(id: "artist", title: "Artist", width: 0.3, value: \.artist),
    TrackColumn(id: "album", title: "Album", width: 0.3, value: \.album),
    TrackColumn(id: "year", title: "Year", width: 56, value: \.year),
    TrackColumn(id: "time", title: "Time", width: 56, value: \.duration),
    TrackColumn(id: "dateAdded", title: "Date Added", width: 96, value: \.addedText),
    TrackColumn(id: "status", title: "Status", width: 84, value: \.title),
    TrackColumn(id: "sync", title: "", width: 18, value: \.title, locked: true),
]
private let columns = trackColumns
private let favoriteColumn = 0
/// The title column carries the cover and the lyrics mark.
private let titleColumn = 2
private let statusColumn = 8
private let syncColumn = 9

func subscriptionStatusPresentation(for state: SubscribedTrackState) -> (text: String, tooltip: String, isError: Bool) {
    switch state {
    case .available(false):
        return ("✓", "In Library", false)
    case .available(true):
        return ("▶ YouTube", "Downloaded from YouTube", false)
    case .waiting:
        return ("…", "Waiting to download", false)
    case .searching(let resolver):
        return ("Searching…", "Searching \(resolver)…", false)
    case .downloading(let resolver, let progress):
        let pct = Int((progress * 100).rounded())
        return (pct > 0 ? "\(pct)%" : "Downloading…", "Downloading from \(resolver) (\(pct)%)", false)
    case .notFound:
        return ("!", "Not found in any download source", true)
    case .failed(let reason):
        return ("⚠ Failed", reason, true)
    case .noDownloadSource:
        return ("⊘ No Source", "Enable a download source in Settings › Advanced", true)
    }
}

extension TrackRow {
    /// The day the song was added, as `2026-11-13`; "" when unknown. Only computed for visible cells.
    var addedText: String {
        guard let dateAdded else { return "" }
        #if canImport(Darwin)
        var t = time_t(dateAdded.timeIntervalSince1970)
        var tm = Darwin.tm()
        localtime_r(&t, &tm)
        let year = Int(tm.tm_year) + 1900
        let month = Int(tm.tm_mon) + 1
        let day = Int(tm.tm_mday)
        return "\(year)-\(month < 10 ? "0" : "")\(month)-\(day < 10 ? "0" : "")\(day)"
        #else
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: dateAdded)
        guard let year = parts.year, let month = parts.month, let day = parts.day else { return "" }
        return "\(year)-\(month < 10 ? "0" : "")\(month)-\(day < 10 ? "0" : "")\(day)"
        #endif
    }
}

/// The icon of a row's favorite state, in the style chosen in Settings.
@MainActor
func favoriteSymbol(_ favorite: Bool) -> String {
    let icon = ListAppearance.shared.favoriteIcon
    return favorite ? icon.filled : icon.outline
}

extension Array {
    /// O(1) identity check: true when both arrays share one buffer (copies, not equal values).
    /// Lets each native table skip reloading on redraws that didn't change its rows.
    func sameStorage(as other: [Element]) -> Bool {
        count == other.count
            && withUnsafeBufferPointer { a in other.withUnsafeBufferPointer { a.baseAddress == $0.baseAddress } }
    }
}

#if canImport(AppKitBackend)
    import AppKit
    import AppKitBackend

    struct TrackTable: NSViewRepresentable {
        /// nil keeps the rows already shown.
        var rows: [TrackRow]?
        var isActive = true
        var onPlay: (TrackRow, [TrackRow]) -> Void = { _, _ in }
        var artworkFolder: URL?
        var playlists: [Playlist] = []
        var onAddToPlaylist: ([String], String) -> Void = { _, _ in }
        var currentPlaylistID: String?
        var onRemoveFromPlaylist: ([String], String) -> Void = { _, _ in }
        var onReorderPlaylist: (([String], Int) -> Void)? = nil
        var onSelectionChange: ([String]) -> Void = { _ in }
        /// Rows that keep the same key belong to one list: its selection survives a reload.
        var viewKey = ""
        /// A different scope starts from the list's own order again (Recently Added: newest first).
        var sortScope = ""
        /// Which list is displayed, controlling default columns and per-list column toggles.
        var listKind: TrackListKind = .allSongs
        /// nil hides the favorite icon (lists of things that can't be favorites).
        var onToggleFavorite: (([String], Bool) -> Void)?
        /// Non-nil on subscribed playlists (`SUB-6`): shows the Status column and enables retry.
        var subscriptionPlaylistID: String? = nil
        var subscriptionStates: [String: SubscribedTrackState] = [:]
        var subscriptionRevision: Int = 0
        var onRetrySubscribedTrack: ((String, String) -> Void)? = nil
        /// The row menu's removal command (the iPod's Music tab deletes rather than removes).
        var removeTitle = "Remove from Playlist"

        func makeCoordinator() -> Coordinator { Coordinator() }

        func makeNSView(context: Context) -> UnderToolbarHost {
            let table = MusicTrackTable()
            table.coordinator = context.coordinator
            table.target = context.coordinator
            table.doubleAction = #selector(Coordinator.playSelected(_:))
            if #available(macOS 11, *) { table.style = .inset }
            table.backgroundColor = .clear
            table.usesAlternatingRowBackgroundColors = false
            table.gridStyleMask = []
            table.rowHeight = 42
            table.allowsMultipleSelection = true
            table.allowsColumnReordering = true
            table.wantsLayer = true
            table.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
            table.registerForDraggedTypes([.string])
            table.columnAutoresizingStyle = .noColumnAutoresizing
            for (i, column) in columns.enumerated() {
                let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("\(i)"))
                c.title = column.title
                c.width = column.width >= 1 ? column.width : 150
                table.addTableColumn(c)
            }
            table.headerView = TranslucentHeaderView()
            table.dataSource = context.coordinator
            table.delegate = context.coordinator
            // Right-click anywhere on the header: which columns to show.
            let menu = NSMenu()
            menu.delegate = context.coordinator
            menu.autoenablesItems = false
            table.headerView?.menu = menu
            context.coordinator.table = table
            context.coordinator.listKind = listKind
            context.coordinator.showsFavorites = (onToggleFavorite != nil)
            context.coordinator.applyColumns()
            ListAppearance.shared.observe(context.coordinator) { [weak coordinator = context.coordinator] in
                coordinator?.appearanceChanged()
            }
            SyncSelectionController.shared.observe(context.coordinator) { [weak coordinator = context.coordinator] in
                coordinator?.syncSelectionChanged()
            }

            let scroll = TrackScrollView()
            scroll.documentView = table
            scroll.hasVerticalScroller = true
            scroll.drawsBackground = false
            scroll.contentView.drawsBackground = false
            return UnderToolbarHost(scroll)
        }

        func updateNSView(_ host: UnderToolbarHost, context: Context) {
            let scroll = host.scroll
            host.refresh()
            let coordinator = context.coordinator
            defer { NativePlaybackReveal.apply() }
            coordinator.onPlay = onPlay
            coordinator.artworkFolder = artworkFolder
            coordinator.playlists = playlists
            coordinator.onAddToPlaylist = onAddToPlaylist
            coordinator.currentPlaylistID = currentPlaylistID
            coordinator.onRemoveFromPlaylist = onRemoveFromPlaylist
            coordinator.onReorderPlaylist = onReorderPlaylist
            coordinator.onSelectionChange = onSelectionChange
            let showsFavorites = onToggleFavorite != nil
            let favoritesChanged = coordinator.showsFavorites != showsFavorites
            coordinator.onToggleFavorite = onToggleFavorite
            coordinator.showsFavorites = showsFavorites
            let subChanged = coordinator.subscriptionPlaylistID != subscriptionPlaylistID
            let subRevChanged = coordinator.subscriptionRevision != subscriptionRevision
            let listKindChanged = coordinator.listKind != listKind
            coordinator.listKind = listKind
            coordinator.subscriptionPlaylistID = subscriptionPlaylistID
            coordinator.subscriptionStates = subscriptionStates
            coordinator.subscriptionRevision = subscriptionRevision
            coordinator.onRetrySubscribedTrack = onRetrySubscribedTrack
            coordinator.removeTitle = removeTitle
            coordinator.setActive(isActive, in: scroll)
            if isActive { NativePlaybackReveal.active = coordinator }
            guard let table = scroll.documentView as? NSTableView else { return }
            if subChanged || listKindChanged || favoritesChanged {
                coordinator.applyColumns()
            }
            if coordinator.sortScope != sortScope {
                coordinator.sortScope = sortScope
                coordinator.resetSort(in: table)
            }
            // Same array storage means same rows: skip the reload on unrelated redraws.
            guard let rows, !coordinator.sourceRows.sameStorage(as: rows) else {
                if favoritesChanged { coordinator.reloadFavoriteCells() }
                if subRevChanged && subscriptionPlaylistID != nil { coordinator.reloadStatusCells() }
                return
            }
            coordinator.setRows(rows, in: table, keepSelection: coordinator.viewKey == viewKey)
            coordinator.viewKey = viewKey
        }

        @MainActor
        final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
            weak var table: NSTableView?
            var viewKey = ""
            var sortScope = ""
            var listKind: TrackListKind = .allSongs
            var showsFavorites = false
            var onToggleFavorite: (([String], Bool) -> Void)?
            var rows: [TrackRow] = []
            var sourceRows: [TrackRow] = []
            var isActive = true
            var onPlay: (TrackRow, [TrackRow]) -> Void = { _, _ in }
            var artworkFolder: URL?
            var showsArtwork = true
            var playlists: [Playlist] = []
            var onAddToPlaylist: ([String], String) -> Void = { _, _ in }
            var currentPlaylistID: String?
            var onRemoveFromPlaylist: ([String], String) -> Void = { _, _ in }
            var onReorderPlaylist: (([String], Int) -> Void)?
            var onSelectionChange: ([String]) -> Void = { _ in }
            var subscriptionPlaylistID: String?
            var subscriptionStates: [String: SubscribedTrackState] = [:]
            var subscriptionRevision = 0
            var onRetrySubscribedTrack: ((String, String) -> Void)?
            var removeTitle = "Remove from Playlist"
            private var canReorderPlaylist: Bool {
                currentPlaylistID != nil && !sort.isSorted && onReorderPlaylist != nil
            }
            func tableViewSelectionDidChange(_ notification: Notification) {
                guard let table = notification.object as? NSTableView else { return }
                onSelectionChange(table.selectedRowIndexes.compactMap { rows.indices.contains($0) ? rows[$0].id : nil })
                (table as? MusicTrackTable)?.updateTrackInfoCommand()
            }
            @objc func playSelected(_ sender: NSTableView) {
                guard isActive, rows.indices.contains(sender.clickedRow), rows[sender.clickedRow].path != nil else { return }
                // A quick second click on the favorite icon toggles it again; it doesn't play.
                if let event = NSApp.currentEvent, sender.hitTest(sender.superview?.convert(event.locationInWindow, from: nil) ?? .zero) is FavoriteButton { return }
                onPlay(rows[sender.clickedRow], rows)
            }

            // MARK: Favorites

            /// The clicked row, or the whole selection when the row is part of it. A mixed selection
            /// becomes all favorites. Neither the selection nor playback changes.
            func toggleFavorite(row: Int) {
                guard isActive, let table, let onToggleFavorite, rows.indices.contains(row) else { return }
                let selected = table.selectedRowIndexes
                let targets = (selected.contains(row) ? selected : IndexSet(integer: row)).compactMap { rows.indices.contains($0) ? rows[$0] : nil }
                let favorite = targets.contains { !ListAppearance.shared.isFavorite($0) }
                onToggleFavorite(targets.map(\.id), favorite)
            }

            private var showsSyncCheckboxes: Bool {
                SyncSelectionController.shared.isConnected
                    && [.allSongs, .recentMusic, .favorites, .playlist, .album].contains(listKind)
            }

            func toggleSync(row: Int) {
                guard isActive, let table, showsSyncCheckboxes, rows.indices.contains(row) else { return }
                let selected = table.selectedRowIndexes
                let targets = (selected.contains(row) ? selected : IndexSet(integer: row))
                    .compactMap { rows.indices.contains($0) && rows[$0].path != nil ? rows[$0].id : nil }
                guard !targets.isEmpty else { return }
                let shouldInclude = targets.contains { !SyncSelectionController.shared.isIncluded(trackID: $0) }
                SyncSelectionController.shared.setIncluded(shouldInclude, trackIDs: targets)
            }

            func reloadSyncCells() {
                guard let table else { return }
                let column = table.column(withIdentifier: NSUserInterfaceItemIdentifier("\(syncColumn)"))
                guard column >= 0 else { return }
                let visible = table.rows(in: table.visibleRect)
                guard visible.length > 0 else { return }
                table.reloadData(forRowIndexes: IndexSet(integersIn: visible.location..<NSMaxRange(visible)), columnIndexes: IndexSet(integer: column))
                table.needsDisplay = true
            }

            func syncSelectionChanged() {
                applyColumns()
                reloadSyncCells()
            }

            /// Only the visible favorite cells are redrawn: selection and scroll position stay.
            func reloadFavoriteCells() {
                guard let table else { return }
                let colID = showsFavorites ? "\(favoriteColumn)" : "\(titleColumn)"
                let column = table.column(withIdentifier: NSUserInterfaceItemIdentifier(colID))
                guard column >= 0 else { return }
                let visible = table.rows(in: table.visibleRect)
                guard visible.length > 0 else { return }
                table.reloadData(forRowIndexes: IndexSet(integersIn: visible.location..<NSMaxRange(visible)), columnIndexes: IndexSet(integer: column))
                table.needsDisplay = true
            }

            /// Only the visible title cells are redrawn: selection and scroll position stay.
            func reloadTitleCells() {
                guard let table else { return }
                let column = table.column(withIdentifier: NSUserInterfaceItemIdentifier("\(titleColumn)"))
                guard column >= 0 else { return }
                let visible = table.rows(in: table.visibleRect)
                guard visible.length > 0 else { return }
                table.reloadData(forRowIndexes: IndexSet(integersIn: visible.location..<NSMaxRange(visible)), columnIndexes: IndexSet(integer: column))
                table.needsDisplay = true
            }

            func reloadStatusCells() {
                guard let table else { return }
                let column = table.column(withIdentifier: NSUserInterfaceItemIdentifier("\(statusColumn)"))
                guard column >= 0 else { return }
                let visible = table.rows(in: table.visibleRect)
                guard visible.length > 0 else { return }
                table.reloadData(forRowIndexes: IndexSet(integersIn: visible.location..<NSMaxRange(visible)), columnIndexes: IndexSet(integer: column))
                table.needsDisplay = true
            }

            /// The favorite icon, a pending favorite or the visible columns changed.
            func appearanceChanged() {
                applyColumns()
                reloadFavoriteCells()
            }

            // MARK: Columns

            /// Shows and hides the native columns; no reload, so the scroll position stays.
            func applyColumns() {
                guard let table else { return }
                let hidden = ListAppearance.shared.hiddenColumns(for: listKind)
                var changed = false
                for column in table.tableColumns {
                    guard let index = Int(column.identifier.rawValue), columns.indices.contains(index) else { continue }
                    let hide: Bool
                    if columns[index].id == "status" {
                        hide = (subscriptionPlaylistID == nil)
                    } else if columns[index].id == "favorite" {
                        hide = !showsFavorites
                    } else if columns[index].id == "sync" {
                        hide = !showsSyncCheckboxes
                    } else {
                        hide = !columns[index].locked && hidden.contains(columns[index].id)
                    }
                    if column.isHidden != hide { column.isHidden = hide; changed = true }
                }
                guard changed else { return }
                // Sorted on a column that just went away: back to the list's own order.
                if let sortColumn = sort.column, table.tableColumns.indices.contains(sortColumn), table.tableColumns[sortColumn].isHidden {
                    resetSort(in: table)
                }
                table.enclosingScrollView?.tile()
            }

            func menuNeedsUpdate(_ menu: NSMenu) {
                menu.removeAllItems()
                let hidden = ListAppearance.shared.hiddenColumns(for: listKind)
                for column in columns where column.id != "status" && column.id != "favorite" && column.id != "sync" {
                    let item = NSMenuItem(title: column.menuTitle, action: #selector(toggleColumn(_:)), keyEquivalent: "")
                    item.target = self
                    item.representedObject = column.id
                    item.state = column.locked || !hidden.contains(column.id) ? .on : .off
                    item.isEnabled = !column.locked
                    menu.addItem(item)
                }
            }

            @objc private func toggleColumn(_ sender: NSMenuItem) {
                guard let id = sender.representedObject as? String else { return }
                ListAppearance.shared.setColumn(id, hidden: sender.state == .on, for: listKind)
            }

            func resetSort(in table: NSTableView) {
                guard sort.isSorted else { return }
                sort.reset()
                updateHeaderTitles(in: table)
                applySort(in: table)
            }
            /// Column, direction and header clicks: shared (`TrackListSort`, tested in iPodKit).
            private var sort = TrackListSort()
            private func updateHeaderTitles(in table: NSTableView) {
                for column in table.tableColumns {
                    guard let i = Int(column.identifier.rawValue), columns.indices.contains(i), i != favoriteColumn, i != syncColumn else { continue }
                    column.title = sort.title(columns[i].title, column: i)
                }
                table.headerView?.needsDisplay = true
            }
            private func selectedIDs(in table: NSTableView) -> Set<String> {
                Set(table.selectedRowIndexes.compactMap { rows.indices.contains($0) ? rows[$0].id : nil })
            }
            private func select(_ selected: Set<String>, in table: NSTableView) {
                table.selectRowIndexes(IndexSet(TrackListSort.reselect(selected, in: rows, id: \.id)), byExtendingSelection: false)
            }
            private var sortRevision = 0

            /// - Parameter keepSelection: the same list with new rows (an import batch, a favorite saved,
            ///   a search): the selected songs stay selected. Another list starts with none.
            func setRows(_ rows: [TrackRow], in table: NSTableView, keepSelection: Bool = false) {
                if sourceRows == rows { return }
                let selected = keepSelection ? selectedIDs(in: table) : []
                sourceRows = rows
                if sort.isSorted {
                    if !keepSelection {
                        self.rows = []
                        table.reloadData()
                        table.deselectAll(nil)
                    }
                    applySort(in: table)
                    return
                }
                self.rows = rows
                table.reloadData()
                if selected.isEmpty { table.deselectAll(nil) } else { select(selected, in: table) }
                sortRevision += 1
            }

            /// Every other song sits on a subtle translucent rounded card over the frosted surface.
            var cardRows = true
            /// Called when a row's view is made (a song scrolling into view): the Album page fades it in.
            var onRowAdded: ((NSTableRowView, Int) -> Void)?
            private static let rowViewID = NSUserInterfaceItemIdentifier("trackRow")
            func tableView(_ tableView: NSTableView, didAdd rowView: NSTableRowView, forRow row: Int) {
                onRowAdded?(rowView, row)
            }
            func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
                let view = (tableView.makeView(withIdentifier: Self.rowViewID, owner: nil) as? RoundedTrackRowView) ?? {
                    let v = RoundedTrackRowView()
                    v.identifier = Self.rowViewID
                    return v
                }()
                view.isCard = cardRows && row % 2 == 0
                return view
            }

            func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
                guard canReorderPlaylist,
                      let text = info.draggingPasteboard.string(forType: .string),
                      text == TrackDrag.payload, !TrackDrag.reorderIDs.isEmpty else { return [] }
                tableView.setDropRow(row, dropOperation: .above)
                return .move
            }

            func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
                guard canReorderPlaylist,
                      let text = info.draggingPasteboard.string(forType: .string),
                      text == TrackDrag.payload, !TrackDrag.reorderIDs.isEmpty else { return false }
                let ids = TrackDrag.reorderIDs
                onReorderPlaylist?(ids, row)
                return true
            }

            func tableView(_ tableView: NSTableView, shouldReorderColumn columnIndex: Int, toColumn newColumnIndex: Int) -> Bool {
                guard tableView.tableColumns.indices.contains(columnIndex),
                      let index = Int(tableView.tableColumns[columnIndex].identifier.rawValue),
                      index != favoriteColumn, index != syncColumn else { return false }
                let favCol = tableView.column(withIdentifier: NSUserInterfaceItemIdentifier("\(favoriteColumn)"))
                let syncCol = tableView.column(withIdentifier: NSUserInterfaceItemIdentifier("\(syncColumn)"))
                if favCol >= 0, newColumnIndex <= favCol { return false }
                if syncCol >= 0, newColumnIndex >= syncCol { return false }
                return true
            }

            func tableView(_ tableView: NSTableView, didClick tableColumn: NSTableColumn) {
                guard let index = Int(tableColumn.identifier.rawValue), columns.indices.contains(index), index != favoriteColumn, index != syncColumn else { return }
                sort.clickHeader(index, inPlaylist: currentPlaylistID != nil)
                updateHeaderTitles(in: tableView)
                applySort(in: tableView)
            }

            private func applySort(in table: NSTableView) {
                sortRevision += 1
                let revision = sortRevision
                let source = sourceRows
                guard let sortColumn = sort.column else { rows = source; table.reloadData(); return }
                let key = columns[sortColumn].value
                let kind: TrackListSort.Kind = switch columns[sortColumn].id {
                case "dateAdded": .date
                case "time": .duration
                default: .text
                }
                let sort = sort
                Task { [weak self, weak table] in
                    let sorted = await Task.detached(priority: .userInitiated) {
                        sort.sorted(source, kind: kind, text: { $0[keyPath: key] }, date: \.dateAdded)
                    }.value
                    guard let self, let table, self.sortRevision == revision else { return }
                    let selected = self.selectedIDs(in: table)
                    self.rows = sorted
                    table.reloadData()
                    self.select(selected, in: table)
                }
            }
            func setActive(_ active: Bool, in scroll: NSScrollView) {
                if isActive && !active {
                    dragPayload = nil
                    TrackDrag.end()
                }
                isActive = active
                scroll.isHidden = !active
                scroll.setAccessibilityHidden(!active)
            }
            private let cellID = NSUserInterfaceItemIdentifier("cell")
            private let titleCellID = NSUserInterfaceItemIdentifier("titleCell")
            private let favoriteCellID = NSUserInterfaceItemIdentifier("favoriteCell")
            private let syncCellID = NSUserInterfaceItemIdentifier("syncCell")

            private var dragPayload: String?
            func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
                guard isActive else { return nil }
                if dragPayload == nil {
                    let indexes = tableView.selectedRowIndexes.contains(row) ? tableView.selectedRowIndexes : IndexSet(integer: row)
                    // Only resolved local/downloaded tracks carry a UUID suitable for iPod sync or playlist matching.
                    let downloadedIDs = indexes.compactMap { rows.indices.contains($0) && rows[$0].path != nil ? rows[$0].id : nil }
                    let allSelectedIDs = indexes.compactMap { rows.indices.contains($0) ? rows[$0].id : nil }
                    let reorderTargets = canReorderPlaylist && subscriptionPlaylistID != nil ? allSelectedIDs : downloadedIDs
                    dragPayload = TrackDrag.begin(downloadedIDs, reorderTargets: reorderTargets)
                }
                guard let dragPayload else { return nil }
                let item = NSPasteboardItem()
                item.setString(dragPayload, forType: .string)
                return item
            }
            func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
                dragPayload = nil
                TrackDrag.end()
            }

            func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

            func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
                guard let tableColumn, let index = Int(tableColumn.identifier.rawValue) else { return nil }
                let rowModel = rows[row]
                let isUnavailable = rowModel.path == nil
                if index == favoriteColumn {
                    let cell = (tableView.makeView(withIdentifier: favoriteCellID, owner: nil) as? FavoriteTrackCell) ?? {
                        let created = FavoriteTrackCell()
                        created.identifier = favoriteCellID
                        return created
                    }()
                    if showsFavorites && !isUnavailable {
                        cell.favorite.isHidden = false
                        cell.favorite.show(ListAppearance.shared.isFavorite(rowModel)) { [weak self, weak tableView, weak cell] in
                            guard let self, let tableView, let cell else { return }
                            self.toggleFavorite(row: tableView.row(for: cell))
                        }
                    } else {
                        cell.favorite.isHidden = true
                    }
                    return cell
                }
                if index == syncColumn {
                    let cell = (tableView.makeView(withIdentifier: syncCellID, owner: nil) as? SyncTrackCell) ?? {
                        let created = SyncTrackCell()
                        created.identifier = syncCellID
                        return created
                    }()
                    if showsSyncCheckboxes && !isUnavailable {
                        let included = SyncSelectionController.shared.isIncluded(trackID: rowModel.id)
                        cell.checkbox.isHidden = false
                        cell.show(included) { [weak self, weak tableView, weak cell] in
                            guard let self, let tableView, let cell else { return }
                            self.toggleSync(row: tableView.row(for: cell))
                        }
                        if let musicTable = tableView as? MusicTrackTable {
                            let rowView = musicTable.rowView(atRow: row, makeIfNecessary: false) as? RoundedTrackRowView
                            cell.updateContext(
                                hovered: row == musicTable.hoveredRow,
                                selected: musicTable.selectedRowIndexes.contains(row),
                                emphasized: rowView?.isEmphasized ?? true
                            )
                        }
                    } else {
                        cell.checkbox.isHidden = true
                    }
                    return cell
                }
                let isTitle = index == titleColumn
                let id = isTitle ? titleCellID : cellID
                let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? CenteredTrackCell) ?? {
                    let created = CenteredTrackCell()
                    created.identifier = id
                    return created
                }()
                if columns[index].id == "status" {
                    if let key = rowModel.subscriptionKey, let state = subscriptionStates[key] {
                        let pres = subscriptionStatusPresentation(for: state)
                        cell.label.stringValue = pres.text
                        cell.label.textColor = pres.isError ? .systemOrange : .secondaryLabelColor
                        cell.toolTip = pres.tooltip
                    } else {
                        cell.label.stringValue = isUnavailable ? "…" : "✓"
                        cell.label.textColor = .secondaryLabelColor
                        cell.toolTip = nil
                    }
                    return cell
                }
                cell.toolTip = nil
                let isTime = columns[index].id == "time"
                cell.label.alignment = isTime ? .right : .left
                let value = rowModel[keyPath: columns[index].value]
                // A list without the clickable icon (an album's songs in the grid) still marks its favorites.
                cell.label.stringValue = isTitle && !showsFavorites && rowModel.isFavorite
                    ? ListAppearance.shared.favoriteIcon.filledCharacter + "  " + value : value
                cell.label.textColor = isUnavailable ? .secondaryLabelColor : .labelColor
                guard isTitle else { return cell }
                cell.setLyrics(rowModel.hasLyrics)
                cell.showArtwork(showsArtwork ? rowModel.artworkKey.flatMap { artworkFolder?.appendingPathComponent($0 + ".jpg", isDirectory: false) } : nil,
                                 reservesSpace: showsArtwork)
                return cell
            }
        }
    }

    /// Translucent rounded card/selection row backed by one CALayer for zero CPU rasterization while scrolling.
    final class RoundedTrackRowView: NSTableRowView {
        private let cardLayer = CALayer()
        var isCard = false { didSet { if isCard != oldValue { updateCardAppearance() } } }
        var fillsFullRow = false {
            didSet {
                guard fillsFullRow != oldValue else { return }
                cardLayer.cornerRadius = fillsFullRow ? 0 : 6
                needsLayout = true
            }
        }

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            cardLayer.cornerRadius = 6
            if #available(macOS 10.15, *) { cardLayer.cornerCurve = .continuous }
            layer?.addSublayer(cardLayer)
        }
        required init?(coder: NSCoder) { fatalError() }

        override var isSelected: Bool {
            didSet {
                if isSelected != oldValue {
                    updateCardAppearance()
                    updateSyncCellContext()
                }
            }
        }
        var isHovered = false {
            didSet {
                if isHovered != oldValue {
                    updateSyncCellContext()
                }
            }
        }
        override var isEmphasized: Bool {
            didSet {
                if isEmphasized != oldValue {
                    updateCardAppearance()
                    updateSyncCellContext()
                }
            }
        }

        private func updateSyncCellContext() {
            for view in subviews {
                if let syncCell = view as? SyncTrackCell {
                    syncCell.updateContext(hovered: isHovered, selected: isSelected, emphasized: isEmphasized)
                }
            }
        }
        override var selectionHighlightStyle: NSTableView.SelectionHighlightStyle {
            didSet { if selectionHighlightStyle != oldValue { updateCardAppearance() } }
        }
        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            updateCardAppearance()
        }
        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            cardLayer.frame = fillsFullRow ? bounds : bounds.insetBy(dx: 6, dy: 1)
            CATransaction.commit()
        }
        override func drawBackground(in dirtyRect: NSRect) {}
        override func drawSelection(in dirtyRect: NSRect) {}

        private func updateCardAppearance() {
            let saved = NSAppearance.current
            NSAppearance.current = effectiveAppearance
            defer { NSAppearance.current = saved }
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let color: CGColor?
            if isSelected && selectionHighlightStyle != .none {
                color = trackSelectionColor(emphasized: isEmphasized).cgColor
            } else if isCard {
                color = (isDark
                    ? NSColor.white.withAlphaComponent(0.038)
                    : NSColor.black.withAlphaComponent(0.032)).cgColor
            } else {
                color = nil
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            cardLayer.backgroundColor = color
            CATransaction.commit()
        }
    }

    class MusicTrackTable: NSTableView {
        override var isOpaque: Bool { false }
        override func drawBackground(inClipRect clipRect: NSRect) {}
        weak var coordinator: TrackTable.Coordinator?
        private(set) var hoveredRow = -1
        private var hoverTrackingArea: NSTrackingArea?

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
            let area = NSTrackingArea(
                rect: bounds,
                options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect],
                owner: self
            )
            addTrackingArea(area)
            hoverTrackingArea = area
        }

        override func mouseMoved(with event: NSEvent) {
            let pt = convert(event.locationInWindow, from: nil)
            setHoveredRow(row(at: pt))
            super.mouseMoved(with: event)
        }

        override func mouseExited(with event: NSEvent) {
            setHoveredRow(-1)
            super.mouseExited(with: event)
        }

        private func setHoveredRow(_ next: Int) {
            guard next != hoveredRow else { return }
            if hoveredRow >= 0, hoveredRow < numberOfRows {
                (rowView(atRow: hoveredRow, makeIfNecessary: false) as? RoundedTrackRowView)?.isHovered = false
            }
            hoveredRow = next
            if next >= 0, next < numberOfRows {
                (rowView(atRow: next, makeIfNecessary: false) as? RoundedTrackRowView)?.isHovered = true
            }
        }

        override func mouseDown(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            let hit = hitTest(point)
            if let button = hit as? FavoriteButton, !button.isHidden {
                button.performClick(nil)
                return
            }
            if let cell = hit as? FavoriteTrackCell ?? hit?.superview as? FavoriteTrackCell,
               !cell.favorite.isHidden,
               cell.favorite.bounds.insetBy(dx: -4, dy: -6).contains(cell.favorite.convert(point, from: self)) {
                cell.favorite.performClick(nil)
                return
            }
            if let button = hit as? SyncSelectionSymbolButton, !button.isHidden {
                button.performClick(nil)
                return
            }
            if let cell = hit as? SyncTrackCell ?? hit?.superview as? SyncTrackCell,
               !cell.checkbox.isHidden,
               cell.checkbox.bounds.insetBy(dx: -4, dy: -6).contains(cell.checkbox.convert(point, from: self)) {
                cell.checkbox.performClick(nil)
                return
            }
            super.mouseDown(with: event)
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            menuForRow(row(at: convert(event.locationInWindow, from: nil)))
        }
        func menuForRow(_ clicked: Int) -> NSMenu? {
            guard let coordinator, coordinator.isActive, coordinator.rows.indices.contains(clicked) else { return nil }
            let clickedRow = coordinator.rows[clicked]
            if clickedRow.path == nil {
                guard let key = clickedRow.subscriptionKey, let subPlaylistID = coordinator.subscriptionPlaylistID else { return nil }
                if !selectedRowIndexes.contains(clicked) { selectRowIndexes(IndexSet(integer: clicked), byExtendingSelection: false) }
                let menu = NSMenu()
                if let state = coordinator.subscriptionStates[key] {
                    switch state {
                    case .failed, .notFound, .noDownloadSource:
                        let retry = NSMenuItem(title: "Try Again", action: #selector(retrySubscribedSelection(_:)), keyEquivalent: "")
                        retry.representedObject = [subPlaylistID, key]
                        retry.target = self
                        menu.addItem(retry)
                    default: break
                    }
                }
                let copy = NSMenuItem(title: "Copy Song Info", action: #selector(copySongInfo(_:)), keyEquivalent: "")
                copy.representedObject = clickedRow.artist.isEmpty ? clickedRow.title : "\(clickedRow.artist) - \(clickedRow.title)"
                copy.target = self
                menu.addItem(copy)
                if coordinator.currentPlaylistID != nil {
                    menu.addItem(.separator())
                    let remove = NSMenuItem(title: coordinator.removeTitle, action: #selector(removeFromPlaylist), keyEquivalent: "")
                    remove.target = self
                    menu.addItem(remove)
                }
                return menu
            }
            if !selectedRowIndexes.contains(clicked) { selectRowIndexes(IndexSet(integer: clicked), byExtendingSelection: false) }
            let menu = NSMenu()
            if selectedRowIndexes.count == 1 {
                let play = NSMenuItem(title: "Play", action: #selector(playSelection), keyEquivalent: "")
                play.target = self
                menu.addItem(play)
                menu.addItem(.separator())
            }
            for (title, action) in [("Play Next", #selector(playNext)), ("Add to Queue", #selector(addToQueue))] {
                let item = NSMenuItem(title: title, action: action, keyEquivalent: ""); item.target = self; menu.addItem(item)
            }
            let targetPlaylists = coordinator.playlists.filter { !$0.isFolder && $0.id != coordinator.currentPlaylistID }
            if !targetPlaylists.isEmpty {
                let parent = NSMenuItem(title: "Add to Playlist", action: nil, keyEquivalent: "")
                let choices = NSMenu()
                for playlist in targetPlaylists {
                    let sourceSuffix = playlist.subscriptionID.flatMap { _ in
                        SubscriptionController.shared.subscription(forPlaylistID: playlist.id)?.sourceName
                    }
                    let title = sourceSuffix.map { "\(playlist.name) (\($0))" } ?? playlist.name
                    let item = NSMenuItem(title: title, action: #selector(addToPlaylist(_:)), keyEquivalent: "")
                    item.representedObject = playlist.id
                    item.target = self
                    choices.addItem(item)
                }
                parent.submenu = choices
                menu.addItem(parent)
            }
            if coordinator.currentPlaylistID != nil {
                let remove = NSMenuItem(title: coordinator.removeTitle, action: #selector(removeFromPlaylist), keyEquivalent: "")
                remove.target = self
                menu.addItem(remove)
            }
            let reveal = NSMenuItem(title: "Reveal in Finder", action: #selector(revealSelection), keyEquivalent: "")
            reveal.target = self
            menu.addItem(reveal)
            if selectedRowIndexes.count >= 1 {
                let rows = selectedRowIndexes.compactMap { coordinator.rows.indices.contains($0) ? coordinator.rows[$0] : nil }
                if let batch = BatchLookupCommand.menuItem(for: rows) {
                    menu.addItem(.separator())
                    menu.addItem(batch)
                }
                let title = TrackInfoSelection.title(count: selectedRowIndexes.count)
                let info = NSMenuItem(title: title, action: #selector(showTrackInfo), keyEquivalent: "")
                info.target = self
                menu.addItem(info)
            }
            return menu
        }

        @objc private func retrySubscribedSelection(_ sender: NSMenuItem) {
            guard let pair = sender.representedObject as? [String], pair.count == 2 else { return }
            coordinator?.onRetrySubscribedTrack?(pair[0], pair[1])
        }

        @objc private func copySongInfo(_ sender: NSMenuItem) {
            guard let info = sender.representedObject as? String else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(info, forType: .string)
        }

        override func keyDown(with event: NSEvent) {
            if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
               event.charactersIgnoringModifiers?.lowercased() == "i",
               !selectedRowIndexes.isEmpty {
                showTrackInfo()
                return
            }
            if (event.keyCode == 51 || event.keyCode == 117),
               let coordinator, coordinator.isActive, coordinator.currentPlaylistID != nil,
               !selectedRowIndexes.isEmpty {
                removeFromPlaylist()
                return
            }
            super.keyDown(with: event)
        }

        func updateTrackInfoCommand() {
            AppCommands.canOpenTrackInfo = { [weak self] in
                guard let self, let coordinator = self.coordinator, coordinator.isActive else { return false }
                return !self.selectedRowIndexes.isEmpty
            }
            AppCommands.openTrackInfo = { [weak self] in
                self?.showTrackInfo()
            }
        }

        @objc private func playSelection() {
            guard let coordinator, coordinator.rows.indices.contains(selectedRow) else { return }
            coordinator.onPlay(coordinator.rows[selectedRow], coordinator.rows)
        }
        @objc private func addToPlaylist(_ sender: NSMenuItem) {
            guard let coordinator, let playlist = sender.representedObject as? String else { return }
            let ids = selectedRowIndexes.compactMap { coordinator.rows.indices.contains($0) ? coordinator.rows[$0].id : nil }
            coordinator.onAddToPlaylist(ids, playlist)
        }
        @objc private func removeFromPlaylist() {
            guard let coordinator, let playlist = coordinator.currentPlaylistID else { return }
            let isSubscribed = coordinator.subscriptionPlaylistID != nil
            let ids = selectedRowIndexes.compactMap { row -> String? in
                guard coordinator.rows.indices.contains(row) else { return nil }
                // Use the per-position occurrence key on subscribed playlists so duplicate songs don't get bulk-deleted.
                return isSubscribed ? (coordinator.rows[row].subscriptionKey ?? coordinator.rows[row].id) : coordinator.rows[row].id
            }
            coordinator.onRemoveFromPlaylist(ids, playlist)
        }

        @objc private func playNext() { enqueueSelection(next: true) }
        @objc private func addToQueue() { enqueueSelection(next: false) }
        private func enqueueSelection(next: Bool) {
            guard let coordinator else { return }
            let selected = selectedRowIndexes.compactMap { coordinator.rows.indices.contains($0) ? coordinator.rows[$0] : nil }
            PlayerArtwork.folder = coordinator.artworkFolder
            PlaybackController.shared.enqueue(selected, next: next)
        }
        @objc private func revealSelection() {
            guard let coordinator else { return }
            let urls = selectedRowIndexes.compactMap { coordinator.rows.indices.contains($0) ? coordinator.rows[$0].path.map { URL(fileURLWithPath: $0) } : nil }
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        }

        @objc private func showTrackInfo() {
            guard let coordinator, coordinator.isActive else { return }
            let indices = selectedRowIndexes.filter { coordinator.rows.indices.contains($0) }.sorted()
            guard !indices.isEmpty else { return }
            if indices.count == 1 {
                MetadataEditorController.shared.open(rows: coordinator.rows, index: indices[0])
            } else {
                MetadataEditorController.shared.open(rows: coordinator.rows, indices: indices)
            }
        }
    }

    /// Translucent table column header matching the frosted surface instead of an opaque system bar.
    final class TranslucentHeaderView: NSTableHeaderView {
        private final class PassThroughGlass: NSVisualEffectView {
            override func hitTest(_ point: NSPoint) -> NSView? { nil }
        }
        private final class PassThroughTint: NSBox {
            override func hitTest(_ point: NSPoint) -> NSView? { nil }
        }
        private final class HeaderLabelsView: NSView {
            override var isFlipped: Bool { true }
            override func hitTest(_ point: NSPoint) -> NSView? { nil }
            override func draw(_ dirtyRect: NSRect) {
                guard let header = superview as? NSTableHeaderView, let table = header.tableView else { return }
                let count = table.tableColumns.count
                let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                let dividerColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.12 : 0.10)
                let paragraph = NSMutableParagraphStyle()
                paragraph.lineBreakMode = .byTruncatingTail
                for col in 0..<count {
                    let tableColumn = table.tableColumns[col]
                    guard !tableColumn.isHidden else { continue }
                    let rect = header.headerRect(ofColumn: col)
                    guard !rect.isEmpty, rect.intersects(dirtyRect) else { continue }
                    if let index = Int(tableColumn.identifier.rawValue), columns.indices.contains(index),
                       columns[index].id == "favorite" || columns[index].id == "sync" {
                        continue
                    }
                    let padded = rect.insetBy(dx: 6, dy: 0)
                    let font = tableColumn.headerCell.font ?? NSFont.systemFont(ofSize: 11, weight: .medium)
                    let textHeight = ceil(font.ascender - font.descender)
                    paragraph.alignment = (Int(tableColumn.identifier.rawValue).flatMap { columns.indices.contains($0) ? columns[$0].id : nil } == "time") ? .right : .left
                    let centered = NSRect(x: padded.minX,
                                          y: rect.minY + ((rect.height - textHeight) / 2).rounded(),
                                          width: max(0, padded.width),
                                          height: textHeight)
                    (tableColumn.title as NSString).draw(in: centered, withAttributes: [
                        .font: font,
                        .foregroundColor: NSColor.secondaryLabelColor,
                        .paragraphStyle: paragraph,
                    ])
                    if col < count - 1 {
                        dividerColor.setFill()
                        NSRect(x: rect.maxX - 0.5, y: 6, width: 1, height: max(0, bounds.height - 12)).fill()
                    }
                }
                NSColor.white.withAlphaComponent(isDark ? 0.16 : 0.30).setFill()
                NSRect(x: 0, y: 0, width: bounds.width, height: 0.5).fill()
                dividerColor.setFill()
                NSRect(x: 0, y: bounds.height - 0.5, width: bounds.width, height: 0.5).fill()
            }
        }
        private let glass = PassThroughGlass()
        private let tint = PassThroughTint()
        private let labels = HeaderLabelsView()
        private let contactShadow = GlassHeaderShadow()
        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            glass.material = .underWindowBackground
            glass.blendingMode = .behindWindow
            glass.state = .active
            addSubview(glass)
            tint.boxType = .custom
            tint.borderWidth = 0
            tint.fillColor = GlassDepth.tintColor(for: .elevatedContent)
            addSubview(tint)
            addSubview(labels)
        }
        required init?(coder: NSCoder) { fatalError() }
        override var isOpaque: Bool { false }
        override func draw(_ dirtyRect: NSRect) {}
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            placeContactShadow()
        }
        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            placeContactShadow()
        }
        override func viewDidHide() { super.viewDidHide(); contactShadow.isHidden = true }
        override func viewDidUnhide() { super.viewDidUnhide(); placeContactShadow() }
        private func placeContactShadow() {
            guard window != nil, let scroll = enclosingScrollView else {
                contactShadow.removeFromSuperview()
                return
            }
            if contactShadow.superview !== scroll {
                contactShadow.removeFromSuperview()
                contactShadow.wantsLayer = true
                scroll.addSubview(contactShadow, positioned: .above, relativeTo: nil)
            }
            let headerRect = convert(bounds, to: scroll)
            let content = scroll.contentView.frame
            let height: CGFloat = 8
            let y = scroll.isFlipped ? headerRect.maxY : headerRect.minY - height
            let rect = NSRect(x: content.minX, y: y, width: content.width, height: height)
            if contactShadow.frame != rect { contactShadow.frame = rect }
            contactShadow.isHidden = isHiddenOrHasHiddenAncestor || bounds.height <= 0
        }
        override func setNeedsDisplay(_ invalidRect: NSRect) {
            super.setNeedsDisplay(invalidRect)
            labels.needsDisplay = true
        }
        override func layout() {
            super.layout()
            glass.frame = bounds
            tint.frame = bounds
            labels.frame = bounds
            labels.needsDisplay = true
            placeContactShadow()
        }
    }

    /// Leading favorite column cell: holds only the centered `FavoriteButton`.
    final class FavoriteTrackCell: NSTableCellView {
        let favorite = FavoriteButton()
        override var backgroundStyle: NSView.BackgroundStyle {
            didSet { favorite.emphasized = backgroundStyle == .emphasized }
        }
        override init(frame: NSRect) {
            super.init(frame: frame)
            addSubview(favorite)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func layout() {
            super.layout()
            favorite.frame = NSRect(x: ((bounds.width - 16) / 2).rounded(), y: ((bounds.height - 16) / 2).rounded(), width: 16, height: 16)
        }
    }

    /// Sync selection symbol cell, visible when an iPod is connected.
    final class SyncTrackCell: NSTableCellView {
        let checkbox = SyncSelectionSymbolButton(symbolSize: 13, toolTip: "Sync to iPod")
        override init(frame: NSRect) {
            super.init(frame: frame)
            addSubview(checkbox)
        }
        required init?(coder: NSCoder) { fatalError() }
        func show(_ included: Bool, onToggle: @escaping () -> Void) {
            checkbox.applyIncluded(included)
            checkbox.onToggle = onToggle
        }
        func updateContext(hovered: Bool, selected: Bool, emphasized: Bool) {
            checkbox.isContextHovered = hovered
            checkbox.isContextSelected = selected
            checkbox.isEmphasizedContext = emphasized
        }
        override func layout() {
            super.layout()
            let w: CGFloat = 16
            let h: CGFloat = 16
            checkbox.frame = NSRect(x: ((bounds.width - w) / 2).rounded(), y: ((bounds.height - h) / 2).rounded(), width: w, height: h)
        }
    }

    /// Keep the text centered in the native row, regardless of the row-height preference.
    /// Auxiliary views (`cover`, `lyrics`) are created lazily so text-only columns carry only `label`.
    final class CenteredTrackCell: NSTableCellView {
        private static let lyricsImage = systemSymbol("quote.bubble", pointSize: 12)
        let label = NSTextField(labelWithString: "")
        private var lyrics: NSImageView?
        private var cover: NSImageView?
        private var url: URL?
        private var task: Task<Void, Never>?
        private var reservesSpace = false
        override init(frame: NSRect) {
            super.init(frame: frame)
            label.lineBreakMode = .byTruncatingTail
            addSubview(label)
        }
        func showArtwork(_ newURL: URL?, reservesSpace: Bool) {
            if self.reservesSpace != reservesSpace {
                self.reservesSpace = reservesSpace
                needsLayout = true
            }
            if reservesSpace && cover == nil {
                let imageView = NSImageView()
                imageView.imageScaling = .scaleProportionallyUpOrDown
                imageView.wantsLayer = true
                imageView.layer?.cornerRadius = 5
                imageView.layer?.masksToBounds = true
                addSubview(imageView)
                cover = imageView
                needsLayout = true
            }
            if let cover, cover.isHidden == reservesSpace {
                cover.isHidden = !reservesSpace
            }
            guard url != newURL || (reservesSpace && cover?.image == nil) else { return }
            url = newURL; task?.cancel()
            guard let newURL else {
                cover?.image = reservesSpace ? cover.map { AlbumArtwork.placeholder(for: $0) } : nil
                return
            }
            if let cached = ThumbnailStore.shared.cached(newURL, pixels: 64) {
                cover?.image = cached
                return
            }
            cover?.image = reservesSpace ? cover.map { AlbumArtwork.placeholder(for: $0) } : nil
            task = Task { [weak self] in
                let image = await ThumbnailStore.shared.image(newURL, pixels: 64)
                guard !Task.isCancelled, self?.url == newURL, let image else { return }
                self?.cover?.image = image
            }
        }
        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            if reservesSpace, url == nil, let cover {
                cover.image = AlbumArtwork.placeholder(for: cover)
            }
        }
        func setLyrics(_ available: Bool) {
            if available && lyrics == nil {
                let view = NSImageView()
                view.image = Self.lyricsImage
                view.contentTintColor = .secondaryLabelColor
                view.toolTip = "Lyrics available"
                addSubview(view)
                lyrics = view
                needsLayout = true
            }
            if let lyrics, lyrics.isHidden == available {
                lyrics.isHidden = !available
            }
        }
        override func layout() {
            super.layout()
            let start: CGFloat = reservesSpace ? 42 : 0
            cover?.frame = NSRect(x: 2, y: (bounds.height - 32) / 2, width: 32, height: 32)
            label.frame = NSRect(x: start, y: (bounds.height - 18) / 2, width: max(0, bounds.width - start - (reservesSpace ? 20 : 2)), height: 18)
            lyrics?.frame = NSRect(x: max(0, bounds.width - 16), y: (bounds.height - 14) / 2, width: 14, height: 14)
        }
        required init?(coder: NSCoder) { fatalError() }
    }

    /// The favorite icon of a row, shared by the song lists: outlined and discreet, stronger under
    /// the pointer, filled in the accent color for a favorite. A click toggles the favorite and
    /// nothing else: the table neither selects the row nor starts a drag from a button.
    final class FavoriteButton: NSButton {
        private static var images: [String: NSImage] = [:]
        private var isFavorite = false
        private var hovered = false
        private var symbol = ""
        private var onToggle: () -> Void = {}
        var emphasized = false { didSet { if emphasized != oldValue { tint() } } }

        init() {
            super.init(frame: .zero)
            isBordered = false
            imagePosition = .imageOnly
            imageScaling = .scaleNone
            setButtonType(.momentaryChange)
            focusRingType = .none
            refusesFirstResponder = true
            target = self
            action = #selector(clicked)
        }
        required init?(coder: NSCoder) { fatalError() }

        func show(_ isFavorite: Bool, onToggle: @escaping () -> Void) {
            self.onToggle = onToggle
            self.isFavorite = isFavorite
            let name = favoriteSymbol(isFavorite)
            if name != symbol {
                symbol = name
                // One image per icon for every row.
                if Self.images[name] == nil { Self.images[name] = systemSymbol(name, pointSize: 11) }
                image = Self.images[name]
                toolTip = isFavorite ? "Remove from Favorites" : "Add to Favorites"
                setAccessibilityLabel(toolTip)
            }
            tint()
        }

        private func tint() {
            let color: NSColor = emphasized ? .alternateSelectedControlTextColor
                : isFavorite ? .controlAccentColor : (hovered ? .secondaryLabelColor : .tertiaryLabelColor)
            if contentTintColor != color { contentTintColor = color }
        }

        @objc private func clicked() { onToggle() }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if trackingAreas.isEmpty {
                addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
            }
        }
        override func mouseEntered(with event: NSEvent) { hovered = true; tint() }
        override func mouseExited(with event: NSEvent) { hovered = false; tint() }
    }

    /// Lays the columns out on every resize so all the visible ones fit, as SwiftUI's Table does.
    final class TrackScrollView: NSScrollView {
        override func tile() {
            super.tile()
            guard let table = documentView as? NSTableView, table.tableColumns.count == columns.count
            else { return }
            let shown: [(column: NSTableColumn, spec: TrackColumn)] = table.tableColumns.compactMap { column in
                guard !column.isHidden, let index = Int(column.identifier.rawValue), columns.indices.contains(index) else { return nil }
                return (column, columns[index])
            }
            let spacing = table.intercellSpacing.width * CGFloat(max(0, shown.count - 1))
            let fixed = shown.filter { $0.spec.width >= 1 }.reduce(0) { $0 + $1.spec.width }
            let flexible = max(0, contentView.bounds.width - spacing - fixed - 20).rounded(.down)
            // The shares of the flexible columns left on screen, so they still fill the width.
            let shares = shown.filter { $0.spec.width < 1 }.reduce(0) { $0 + $1.spec.width }
            // Rounding each flexible column down separately leaves up to a few points over, which moved the
            // fixed columns behind them (Year, Time) at every width: the last flexible one takes the exact rest.
            let lastFlexible = shown.last { $0.spec.width < 1 }?.spec.id
            var used: CGFloat = 0
            for (column, spec) in shown {
                if spec.width >= 1 {
                    column.width = spec.width
                } else if spec.id == lastFlexible {
                    column.width = max(0, flexible - used)
                } else {
                    let width = (flexible * spec.width / max(shares, 0.01)).rounded(.down)
                    column.width = width
                    used += width
                }
            }
        }
    }

    /// The main view's own surface: frosted glass, lighter than the sidebar's, following light and
    /// dark mode. Blurs what is behind the window and keeps its state when another app comes forward.
    struct WindowBackground: NSViewRepresentable {
        /// Round the left side only (the sidebar's panel).
        var leftRounded = false
        func makeNSView(context: Context) -> FrostedSurface { FrostedSurface(leftRounded: leftRounded) }
        func updateNSView(_ view: FrostedSurface, context: Context) {}
    }

    /// Squares off the main view's left corners: the panel is clipped by an ancestor layer whose
    /// rounding is switched to the right corners only.
    struct RightCornersOnly: NSViewRepresentable {
        /// False when no sidebar sits at the panel's left: all four corners are round then.
        var squareLeft = true
        func makeNSView(context: Context) -> NSView { let view = RightCornersView(); view.squareLeft = squareLeft; return view }
        func updateNSView(_ view: NSView, context: Context) {
            guard let view = view as? RightCornersView else { return }
            view.squareLeft = squareLeft
            view.apply()
        }
    }

    final class RightCornersView: NSView {
        var squareLeft = true
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
            DispatchQueue.main.async { [weak self] in self?.apply() }
        }
        /// Runs whenever the panel's frame changes, which is what opening or closing the sidebar does.
        override func layout() {
            super.layout()
            apply()
        }
        /// The sidebar's real state decides: square at the left only while it sits there.
        private func sidebarIsBesidePanel() -> Bool {
            var view = superview
            while let current = view {
                if let split = current as? NSCustomSplitView { return split.isSidebarOpen && split.dividerDragEnabled }
                view = current.superview
            }
            return squareLeft
        }
        func apply() {
            let square = sidebarIsBesidePanel()
            var view = superview
            while let current = view {
                if let layer = current.layer, layer.cornerRadius == CGFloat(floatingPanelRadius) {
                    let corners: CACornerMask = square
                        ? [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
                        : [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
                    if layer.maskedCorners != corners { layer.maskedCorners = corners }
                    return
                }
                view = current.superview
            }
        }
    }

    /// Stepped frosted-glass depth tiers: deeper layers become progressively darker while keeping blur.
    enum GlassTier {
        /// Sidebar panel, floating one step below the un-tinted top toolbar / rail (`windowGlass`).
        case sidebar
        /// Master sub-lists (`ArtistList`, `PodcastShowList`) and list chrome above scrolling rows.
        case elevatedContent
        /// Deepest scrollable content plane (`TrackTable`, `AlbumBrowser`, `ArtistDetail`, `AlbumPage`).
        case content
    }

    enum GlassDepth {
        static func tintAlpha(for tier: GlassTier, dark: Bool) -> CGFloat {
            switch (tier, dark) {
            case (.sidebar, true): return 0.18
            case (.sidebar, false): return 0.06
            // Halfway between sidebar and content, so the three planes step down like a staircase.
            case (.elevatedContent, _): return (tintAlpha(for: .sidebar, dark: dark) + tintAlpha(for: .content, dark: dark)) / 2
            case (.content, true): return 0.46
            case (.content, false): return 0.15
            }
        }

        static func tintColor(for tier: GlassTier) -> NSColor {
            NSColor(name: nil) { appearance in
                let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                return NSColor.black.withAlphaComponent(tintAlpha(for: tier, dark: dark))
            }
        }
    }

    final class FrostedSurface: NSView {
        private let glass = NSVisualEffectView()
        private let tint = NSBox()
        private let tintMask = CAShapeLayer()
        private let leftRounded: Bool
        private let tier: GlassTier
        init(tier: GlassTier = .content, leftRounded: Bool = false) {
            self.tier = tier
            self.leftRounded = leftRounded
            super.init(frame: .zero)
            if leftRounded {
                // A mask image, not the layer's corners: those would switch the blur off.
                glass.maskImage = SidebarGlassView.leftRoundedMask(radius: CGFloat(floatingPanelRadius))
                tint.wantsLayer = true
                tint.layer?.mask = tintMask
            }
            commonInit()
        }
        override init(frame: NSRect) {
            tier = .content
            leftRounded = false
            super.init(frame: frame)
            commonInit()
        }
        private func commonInit() {
            glass.material = .underWindowBackground
            glass.blendingMode = .behindWindow
            glass.state = .active
            glass.autoresizingMask = [.width, .height]
            addSubview(glass)
            tint.boxType = .custom
            tint.borderWidth = 0
            tint.fillColor = GlassDepth.tintColor(for: tier)
            tint.autoresizingMask = [.width, .height]
            addSubview(tint)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func layout() {
            super.layout()
            glass.frame = bounds
            tint.frame = bounds
            if leftRounded {
                let r = CGFloat(floatingPanelRadius)
                // Only when the size changed: this runs on every frame of a live resize.
                guard tintMask.frame.size != bounds.size else { return }
                CATransaction.begin(); CATransaction.setDisableActions(true)
                defer { CATransaction.commit() }
                tintMask.frame = bounds
                tintMask.path = CGPath(roundedRect: CGRect(x: 0, y: 0, width: bounds.width + 2 * r, height: bounds.height),
                                       cornerWidth: r, cornerHeight: r, transform: nil)
            }
        }

    }

    struct DevicePageBackground: NSViewRepresentable {
        /// Exposes the one window-level glass shared with the rail and title toolbar.
        func makeNSView(context: Context) -> NSView { NSView() }

        func updateNSView(_ view: NSView, context: Context) {}
    }

    /// Discreet SF-symbol sync toggle (`checkmark.circle.fill`, `checkmark.circle`, `minus.circle`).
    /// Always visible when an iPod is connected with neutral monochrome tint and no hover effect.
    @MainActor final class SyncSelectionSymbolButton: NSButton {
        private static var cachedImages: [String: NSImage] = [:]
        var onToggle: () -> Void = {}
        var isContextHovered = false
        var isContextSelected = false { didSet { if isContextSelected != oldValue { updateAppearance() } } }
        var isEmphasizedContext = false { didSet { if isEmphasizedContext != oldValue { updateAppearance() } } }
        var showsIncludedAtRest = true
        private var symbolSize: CGFloat = 14
        private var currentSymbolName = ""

        override var state: NSControl.StateValue {
            didSet { updateAppearance() }
        }

        init(symbolSize: CGFloat = 14, toolTip: String = "Sync to iPod") {
            self.symbolSize = symbolSize
            super.init(frame: .zero)
            allowsMixedState = false
            isBordered = false
            imagePosition = .imageOnly
            imageScaling = .scaleNone
            setButtonType(.momentaryChange)
            focusRingType = .none
            refusesFirstResponder = true
            self.toolTip = toolTip
            target = self
            action = #selector(clicked)
            updateAppearance()
        }
        required init?(coder: NSCoder) { fatalError() }

        func applySyncState(_ syncState: SyncSelectionState) {
            switch syncState {
            case .all:
                state = .on
                toolTip = "Included in iPod Sync"
            case .partial:
                state = .mixed
                toolTip = "Partially Included in iPod Sync"
            case .none:
                state = .off
                toolTip = "Excluded from iPod Sync"
            }
        }

        func applyIncluded(_ included: Bool) {
            applySyncState(included ? .all : .none)
        }

        @objc private func clicked() { onToggle() }

        private func updateAppearance() {
            let name: String
            switch state {
            case .mixed: name = "minus.circle"
            case .off: name = "checkmark.circle"
            default: name = "checkmark.circle.fill"
            }
            let cacheKey = "\(name):\(Int(symbolSize))"
            if currentSymbolName != cacheKey {
                currentSymbolName = cacheKey
                if Self.cachedImages[cacheKey] == nil {
                    if #available(macOS 11, *) {
                        let cfg = NSImage.SymbolConfiguration(pointSize: symbolSize, weight: .medium)
                        Self.cachedImages[cacheKey] = NSImage(systemSymbolName: name, accessibilityDescription: toolTip)?
                            .withSymbolConfiguration(cfg)
                    }
                }
                image = Self.cachedImages[cacheKey]
            }

            alphaValue = 1.0
            if isEmphasizedContext && isContextSelected {
                contentTintColor = .alternateSelectedControlTextColor
            } else if state == .on {
                contentTintColor = .secondaryLabelColor
            } else {
                contentTintColor = .tertiaryLabelColor
            }
        }
    }
#elseif canImport(GtkBackend)
    import CGtk
    import Gtk
    import GtkBackend

    /// GTK: a GtkColumnView, GTK 4's virtualized table, called through the C API since
    /// SwiftCrossUI doesn't wrap it (and its GtkBackend has no Table at all). The model only
    /// holds one empty item per row: cells read the row by position from a Swift array.
    struct TrackTable: GtkWidgetRepresentable {
        /// nil keeps the rows already shown.
        var rows: [TrackRow]?
        var isActive = true
        var onPlay: (TrackRow, [TrackRow]) -> Void = { _, _ in }
        var artworkFolder: URL?
        var playlists: [Playlist] = []
        var onAddToPlaylist: ([String], String) -> Void = { _, _ in }
        var currentPlaylistID: String?
        var onRemoveFromPlaylist: ([String], String) -> Void = { _, _ in }
        var onReorderPlaylist: (([String], Int) -> Void)? = nil
        var onSelectionChange: ([String]) -> Void = { _ in }
        /// Kept for the same call as on macOS; GTK has no sorting to reset and replaces its model.
        var viewKey = ""
        var sortScope = ""
        var listKind: TrackListKind = .allSongs
        /// nil hides the favorite icon (lists of things that can't be favorites).
        var onToggleFavorite: (([String], Bool) -> Void)?
        /// Non-nil on subscribed playlists (`SUB-6`): shows the Status column and enables retry.
        var subscriptionPlaylistID: String? = nil
        var subscriptionStates: [String: SubscribedTrackState] = [:]
        var subscriptionRevision: Int = 0
        var onRetrySubscribedTrack: ((String, String) -> Void)? = nil
        var removeTitle = "Remove from Playlist"

        func makeCoordinator() -> Coordinator { Coordinator() }

        func makeGtkWidget(context: Context) -> Gtk.Widget {
            let coordinator = context.coordinator
            // The selection takes the model's reference (transfer full): give it one of its own,
            // so the coordinator's unref in deinit stays balanced.
            g_object_ref(cast(coordinator.model))
            let selection = gtk_multi_selection_new(cast(coordinator.model))!
            coordinator.selection = selection
            g_signal_connect_data(cast(selection), "selection-changed", unsafeBitCast(trackSelectionChanged, to: GCallback.self),
                                  Unmanaged.passUnretained(coordinator).toOpaque(), nil, GConnectFlags(rawValue: 0))
            let view = gtk_column_view_new(selection)!
            g_signal_connect_data(cast(view), "activate", unsafeBitCast(activateTrack, to: GCallback.self),
                                  Unmanaged.passUnretained(coordinator).toOpaque(), nil, GConnectFlags(rawValue: 0))
            let drag = gtk_drag_source_new()!
            gtk_drag_source_set_actions(drag, GDK_ACTION_COPY)
            g_signal_connect_data(cast(drag), "prepare", unsafeBitCast(prepareMusicDrag, to: GCallback.self),
                Unmanaged.passUnretained(coordinator).toOpaque(), nil, GConnectFlags(rawValue: 0))
            g_signal_connect_data(cast(drag), "drag-end", unsafeBitCast(endMusicDrag, to: GCallback.self), nil, nil, GConnectFlags(rawValue: 0))
            g_signal_connect_data(cast(drag), "drag-begin", unsafeBitCast(beginMusicDrag, to: GCallback.self), nil, nil, GConnectFlags(rawValue: 0))
            gtk_widget_add_controller(view, cast(drag))
            gtk_column_view_set_show_column_separators(cast(view), 0)
            gtk_widget_add_css_class(view, "data-table")
            // The header's contextual menu: one checked item per column, shared by every header.
            // GTK shows a column's header menu on a secondary click; boolean actions draw the checks.
            let actions = g_simple_action_group_new()!
            let menu = g_menu_new()!
            for column in columns where column.id != "status" && column.id != "favorite" {
                let action = g_simple_action_new_stateful(column.id, nil, g_variant_new_boolean(1))!
                g_simple_action_set_enabled(action, column.locked ? 0 : 1)
                g_signal_connect_data(cast(action), "activate", unsafeBitCast(toggleTrackColumn, to: GCallback.self),
                    Unmanaged.passRetained(ColumnChoice(id: column.id, coordinator: coordinator)).toOpaque(), releaseColumnChoice, GConnectFlags(rawValue: 0))
                g_action_map_add_action(cast(actions), cast(action))
                coordinator.columnActions.append(cast(action))
                g_menu_append(menu, column.menuTitle, "columns." + column.id)
            }
            gtk_widget_insert_action_group(view, "columns", cast(actions))
            g_object_unref(cast(actions))
            for (index, column) in columns.enumerated() {
                let factory = gtk_signal_list_item_factory_new()
                // The handler owns its binding; GLib releases it when the handler goes away.
                let binding = Unmanaged.passRetained(CellBinding(coordinator: coordinator, column: index))
                g_signal_connect_data(cast(factory), "setup", unsafeBitCast(setupCell, to: GCallback.self),
                    Unmanaged.passRetained(CellBinding(coordinator: coordinator, column: index)).toOpaque(), releaseBinding, GConnectFlags(rawValue: 0))
                g_signal_connect_data(cast(factory), "bind", unsafeBitCast(bindCell, to: GCallback.self),
                                      binding.toOpaque(), releaseBinding, GConnectFlags(rawValue: 0))
                if index == titleColumn {
                    g_signal_connect_data(cast(factory), "unbind", unsafeBitCast(unbindTitleCell, to: GCallback.self),
                        Unmanaged.passRetained(CellBinding(coordinator: coordinator, column: index)).toOpaque(), releaseBinding, GConnectFlags(rawValue: 0))
                }
                let c = gtk_column_view_column_new(column.title, cast(factory))
                gtk_column_view_column_set_header_menu(c, cast(menu))
                // The view owns the column; the coordinator only shows and hides it, while the view lives.
                coordinator.columnViews.append(cast(c))
                if column.width >= 1 {
                    gtk_column_view_column_set_fixed_width(c, Int32(column.width))
                } else {
                    gtk_column_view_column_set_expand(c, 1)
                }
                gtk_column_view_column_set_resizable(c, 1)
                gtk_column_view_append_column(cast(view), c)
                g_object_unref(cast(c))
            }
            g_object_unref(cast(menu))
            coordinator.applyColumns()
            ListAppearance.shared.observe(coordinator) { [weak coordinator] in
                coordinator?.applyColumns()
                coordinator?.refreshFavorites()
            }
            let scroll = gtk_scrolled_window_new()!
            gtk_scrolled_window_set_child(cast(scroll), view)
            gtk_widget_set_hexpand(scroll, 1)
            gtk_widget_set_vexpand(scroll, 1)
            return Gtk.Widget(scroll)
        }

        func updateGtkWidget(_ widget: Gtk.Widget, context: Context) {
            let coordinator = context.coordinator
            if coordinator.isActive && !isActive { TrackDrag.end() }
            coordinator.isActive = isActive
            coordinator.onPlay = onPlay
            coordinator.onSelectionChange = onSelectionChange
            coordinator.artworkFolder = artworkFolder
            let dark = context.environment.colorScheme == .dark
            let favoritesChanged = (coordinator.onToggleFavorite == nil) != (onToggleFavorite == nil) || coordinator.dark != dark
            let subChanged = coordinator.subscriptionPlaylistID != subscriptionPlaylistID
            let subRevChanged = coordinator.subscriptionRevision != subscriptionRevision
            let listKindChanged = coordinator.listKind != listKind
            coordinator.listKind = listKind
            coordinator.onToggleFavorite = onToggleFavorite
            coordinator.subscriptionPlaylistID = subscriptionPlaylistID
            coordinator.subscriptionStates = subscriptionStates
            coordinator.subscriptionRevision = subscriptionRevision
            coordinator.onRetrySubscribedTrack = onRetrySubscribedTrack
            coordinator.dark = dark
            if subChanged || listKindChanged { coordinator.applyColumns() }
            if favoritesChanged { coordinator.refreshFavorites() }
            gtk_widget_set_visible(widget.widgetPointer, isActive ? 1 : 0)
            gtk_widget_set_sensitive(widget.widgetPointer, isActive ? 1 : 0)
            // Same rows: keep the model, and with it the selection and scroll position.
            guard let rows, !context.coordinator.rows.sameStorage(as: rows) else {
                if subRevChanged, let rows { context.coordinator.show(rows) }
                return
            }
            context.coordinator.show(rows)
        }

        final class Coordinator {
            let model = gtk_string_list_new(nil)!
            var selection: OpaquePointer?
            var isActive = true
            var rows: [TrackRow] = []
            var onPlay: (TrackRow, [TrackRow]) -> Void = { _, _ in }
            var onSelectionChange: ([String]) -> Void = { _ in }
            var artworkFolder: URL?
            var revision = 0
            var selectedPositions: Set<Int> = []
            var onToggleFavorite: (([String], Bool) -> Void)?
            var subscriptionPlaylistID: String?
            var subscriptionStates: [String: SubscribedTrackState] = [:]
            var subscriptionRevision = 0
            var onRetrySubscribedTrack: ((String, String) -> Void)?
            var dark = false
            var listKind: TrackListKind = .allSongs
            /// The columns and their menu actions, in the order of `trackColumns`.
            var columnViews: [OpaquePointer] = []
            var columnActions: [OpaquePointer] = []
            /// The title cells on screen (list item → row), to redraw their favorite icon alone.
            var titleCells: [OpaquePointer: Int] = [:]

            /// Shows and hides the columns and checks the menu to match; the model isn't touched,
            /// so the selection and the scroll position stay.
            @MainActor func applyColumns() {
                let hidden = ListAppearance.shared.hiddenColumns(for: listKind)
                var actionIndex = 0
                for (index, column) in columns.enumerated() where columnViews.indices.contains(index) {
                    let visible = column.id == "status" ? (subscriptionPlaylistID != nil) : column.id == "favorite" ? false : (column.locked || !hidden.contains(column.id))
                    gtk_column_view_column_set_visible(cast(columnViews[index]), visible ? 1 : 0)
                    if column.id != "status" && column.id != "favorite", columnActions.indices.contains(actionIndex) {
                        g_simple_action_set_state(cast(columnActions[actionIndex]), g_variant_new_boolean(visible ? 1 : 0))
                        actionIndex += 1
                    }
                }
            }

            /// The favorite icon of a title cell, in the chosen style; hidden for rows that can't be favorites.
            @MainActor func showFavorite(_ row: TrackRow, in button: OpaquePointer) {
                let shown = onToggleFavorite != nil && row.path != nil
                gtk_widget_set_visible(cast(button), shown ? 1 : 0)
                guard shown, let label = gtk_button_get_child(cast(button)) else { return }
                let favorite = ListAppearance.shared.isFavorite(row)
                gtk_label_set_markup(cast(label), symbolMarkup(favoriteSymbol(favorite), pointSize: 12, tint: favorite ? .accent : .secondary, dark: dark))
            }

            @MainActor func refreshFavorites() {
                for (item, position) in titleCells where rows.indices.contains(position) {
                    guard let child = gtk_list_item_get_child(cast(item)), let button = gtk_widget_get_last_child(child) else { continue }
                    showFavorite(rows[position], in: cast(button))
                }
            }

            /// The clicked row, or the whole selection when the row is part of it; a mixed selection
            /// becomes all favorites. The selection isn't changed.
            @MainActor func toggleFavorite(position: Int) {
                guard isActive, let onToggleFavorite, rows.indices.contains(position) else { return }
                let targets = (selectedPositions.contains(position) ? selectedPositions.sorted() : [position]).filter { rows.indices.contains($0) }.map { rows[$0] }
                onToggleFavorite(targets.map(\.id), targets.contains { !ListAppearance.shared.isFavorite($0) })
            }

            /// Replaces every item, so GTK rebinds the visible cells: O(rows) tiny objects, no widgets.
            func show(_ newRows: [TrackRow]) {
                let old = rows.count
                revision += 1
                selectedPositions.removeAll()
                titleCells.removeAll()
                rows = newRows
                let empty = strdup("")
                defer { free(empty) }
                var items = [UnsafePointer<CChar>?](repeating: UnsafePointer(empty), count: newRows.count)
                items.append(nil)
                items.withUnsafeMutableBufferPointer {
                    gtk_string_list_splice(model, 0, UInt32(old), $0.baseAddress)
                }
            }

            deinit {
                g_object_unref(cast(model))
            }
        }

        final class CellBinding {
            weak var coordinator: Coordinator?
            let column: Int

            init(coordinator: Coordinator, column: Int) {
                self.coordinator = coordinator
                self.column = column
            }
        }
    }


    private let trackSelectionChanged: @convention(c) (OpaquePointer?, UInt32, UInt32, gpointer?) -> Void = { _, first, count, data in
        guard let data else { return }
        MainActor.assumeIsolated {
            let c = Unmanaged<TrackTable.Coordinator>.fromOpaque(data).takeUnretainedValue()
            guard c.isActive, let selection = c.selection else { return }
            let start = min(Int(first), c.rows.count)
            let end = min(c.rows.count, start + Int(count))
            if start < end {
                for position in start..<end {
                    if gtk_selection_model_is_selected(selection, UInt32(position)) != 0 { c.selectedPositions.insert(position) }
                    else { c.selectedPositions.remove(position) }
                }
            }
            c.onSelectionChange(c.selectedPositions.sorted().map { c.rows[$0].id })
        }
    }
    private let activateTrack: @convention(c) (OpaquePointer?, UInt32, gpointer?) -> Void = { _, position, data in
        guard let data else { return }
        MainActor.assumeIsolated {
            let c = Unmanaged<TrackTable.Coordinator>.fromOpaque(data).takeUnretainedValue()
            if c.isActive, c.rows.indices.contains(Int(position)) { c.onPlay(c.rows[Int(position)], c.rows) }
        }
    }
    private let prepareMusicDrag: @convention(c) (OpaquePointer?, Double, Double, gpointer?) -> UnsafeMutablePointer<GdkContentProvider>? = { _, _, _, data in
        guard let data else { return nil }
        return MainActor.assumeIsolated { () -> UnsafeMutablePointer<GdkContentProvider>? in
            let c = Unmanaged<TrackTable.Coordinator>.fromOpaque(data).takeUnretainedValue()
            guard c.isActive, let selection = c.selection else { return nil }
            let ids = c.rows.indices.filter { gtk_selection_model_is_selected(selection, UInt32($0)) != 0 && c.rows[$0].path != nil }.map { c.rows[$0].id }
            guard let text = TrackDrag.begin(ids) else { return nil }
            var value = GValue()
            g_value_init(&value, g_type_from_name("gchararray"))
            g_value_set_string(&value, text)
            defer { g_value_unset(&value) }
            return gdk_content_provider_new_for_value(&value)
        }
    }
    private let beginMusicDrag: @convention(c) (OpaquePointer?, OpaquePointer?, gpointer?) -> Void = { _, drag, _ in
        MainActor.assumeIsolated {
            showMusicDragCount(drag)
        }
    }
    private let endMusicDrag: @convention(c) (OpaquePointer?, OpaquePointer?, gboolean, gpointer?) -> Void = { _, _, _, _ in
        MainActor.assumeIsolated { TrackDrag.end() }
    }

    /// What a column's menu item carries: the column it shows or hides.
    private final class ColumnChoice {
        let id: String
        weak var coordinator: TrackTable.Coordinator?
        init(id: String, coordinator: TrackTable.Coordinator?) { self.id = id; self.coordinator = coordinator }
    }
    private let releaseColumnChoice: @convention(c) (gpointer?, UnsafeMutablePointer<GClosure>?) -> Void = { data, _ in
        guard let data else { return }
        Unmanaged<ColumnChoice>.fromOpaque(data).release()
    }
    private let toggleTrackColumn: @convention(c) (OpaquePointer?, OpaquePointer?, gpointer?) -> Void = { _, _, data in
        guard let data else { return }
        let choice = Unmanaged<ColumnChoice>.fromOpaque(data).takeUnretainedValue()
        let id = choice.id
        MainActor.assumeIsolated {
            let kind = choice.coordinator?.listKind ?? .allSongs
            ListAppearance.shared.setColumn(id, hidden: !ListAppearance.shared.hiddenColumns(for: kind).contains(id), for: kind)
        }
    }

    /// The favorite button of a title cell: its list item gives the row when it is clicked.
    private final class FavoriteClick {
        weak var coordinator: TrackTable.Coordinator?
        let item: OpaquePointer
        init(coordinator: TrackTable.Coordinator?, item: OpaquePointer) { self.coordinator = coordinator; self.item = item }
    }
    private let releaseFavoriteClick: @convention(c) (gpointer?, UnsafeMutablePointer<GClosure>?) -> Void = { data, _ in
        guard let data else { return }
        Unmanaged<FavoriteClick>.fromOpaque(data).release()
    }
    private let favoriteClicked: @convention(c) (OpaquePointer?, gpointer?) -> Void = { _, data in
        guard let data else { return }
        let click = Unmanaged<FavoriteClick>.fromOpaque(data).takeUnretainedValue()
        MainActor.assumeIsolated {
            click.coordinator?.toggleFavorite(position: Int(gtk_list_item_get_position(cast(click.item))))
        }
    }
    private let unbindTitleCell: @convention(c) (OpaquePointer?, OpaquePointer?, gpointer?) -> Void = { _, item, data in
        guard let data, let item else { return }
        let binding = Unmanaged<TrackTable.CellBinding>.fromOpaque(data).takeUnretainedValue()
        MainActor.assumeIsolated { binding.coordinator?.titleCells[item] = nil }
    }

    private let releaseBinding: @convention(c) (gpointer?, UnsafeMutablePointer<GClosure>?) -> Void = { data, _ in
        guard let data else { return }
        Unmanaged<TrackTable.CellBinding>.fromOpaque(data).release()
    }

    private let setupCell: @convention(c) (OpaquePointer?, OpaquePointer?, gpointer?) -> Void = { _, item, data in
        let label = gtk_label_new(nil)!
        gtk_label_set_xalign(cast(label), 0)
        gtk_label_set_yalign(cast(label), 0.5)
        gtk_label_set_ellipsize(cast(label), PANGO_ELLIPSIZE_END)
        gtk_widget_set_margin_top(label, 6); gtk_widget_set_margin_bottom(label, 6)
        if let data, let item, Unmanaged<TrackTable.CellBinding>.fromOpaque(data).takeUnretainedValue().column == titleColumn {
            let box = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 10)!
            let image = gtk_image_new_from_icon_name("audio-x-generic-symbolic")!
            gtk_image_set_pixel_size(cast(image), 32); gtk_widget_set_size_request(image, 32, 32)
            // The title takes the width; the favorite icon sits at the cell's trailing edge. A
            // button keeps its click: the row is neither selected nor activated by it.
            gtk_widget_set_hexpand(label, 1)
            let favorite = gtk_button_new()!
            gtk_button_set_child(cast(favorite), gtk_label_new(nil))
            gtk_widget_add_css_class(favorite, "flat")
            gtk_widget_set_valign(favorite, GTK_ALIGN_CENTER)
            let coordinator = Unmanaged<TrackTable.CellBinding>.fromOpaque(data).takeUnretainedValue().coordinator
            g_signal_connect_data(cast(favorite), "clicked", unsafeBitCast(favoriteClicked, to: GCallback.self),
                Unmanaged.passRetained(FavoriteClick(coordinator: coordinator, item: item)).toOpaque(), releaseFavoriteClick, GConnectFlags(rawValue: 0))
            gtk_box_append(cast(box), image); gtk_box_append(cast(box), label); gtk_box_append(cast(box), favorite)
            gtk_list_item_set_child(cast(item), box)
        } else { gtk_list_item_set_child(cast(item), label) }
    }

    private let bindCell: @convention(c) (OpaquePointer?, OpaquePointer?, gpointer?) -> Void = { _, item, data in
        guard let data, let child = gtk_list_item_get_child(cast(item)) else { return }
        let binding = Unmanaged<TrackTable.CellBinding>.fromOpaque(data).takeUnretainedValue()
        MainActor.assumeIsolated {
            guard let c = binding.coordinator else { return }
            let position = Int(gtk_list_item_get_position(cast(item)))
            guard c.rows.indices.contains(position) else { return }
            let row = c.rows[position]
            if binding.column != titleColumn {
                if columns[binding.column].id == "status", let key = row.subscriptionKey, let state = c.subscriptionStates[key] {
                    let pres = subscriptionStatusPresentation(for: state)
                    gtk_label_set_text(cast(child), pres.text)
                    gtk_widget_set_tooltip_text(child, pres.tooltip)
                } else {
                    gtk_label_set_text(cast(child), row[keyPath: columns[binding.column].value])
                    gtk_widget_set_tooltip_text(child, nil)
                }
                gtk_widget_set_opacity(child, row.path == nil ? 0.5 : 1.0)
                return
            }
            guard let item, let image = gtk_widget_get_first_child(child), let label = gtk_widget_get_next_sibling(image),
                  let favorite = gtk_widget_get_next_sibling(label) else { return }
            // A list without the clickable icon still marks its favorites.
            gtk_label_set_text(cast(label), c.onToggleFavorite == nil && row.isFavorite ? ListAppearance.shared.favoriteIcon.filledCharacter + "  " + row.title : row.title)
            c.titleCells[item] = position
            c.showFavorite(row, in: cast(favorite))
            gtk_image_set_from_icon_name(cast(image), "audio-x-generic-symbolic")
            guard let folder = c.artworkFolder, let key = row.artworkKey else { return }
            let revision = c.revision
            g_object_ref(cast(item))
            Task { [weak c] in
                defer { g_object_unref(cast(item)) }
                let texture = await GtkThumbnailStore.shared.image(folder.appendingPathComponent(key + ".jpg"), pixels: 64)
                guard let c, c.revision == revision, gtk_list_item_get_position(cast(item)) == UInt32(position),
                      c.rows.indices.contains(position), c.rows[position].id == row.id, let texture else { return }
                gtk_image_set_from_paintable(cast(image), cast(texture.pointer))
            }
        }
    }

#elseif canImport(WinUIBackend)
    import WindowsFoundation
    import UWP
    import WinUI
    import WinUIBackend

    /// WinUI: a virtualized ListView under a header Grid with the table's columns. For now each row
    /// is one line of text (see the comment in makeWinUIElement).
    struct TrackTable: WinUIElementRepresentable {
        /// nil keeps the rows already shown.
        var rows: [TrackRow]?
        var isActive = true
        var onPlay: (TrackRow, [TrackRow]) -> Void = { _, _ in }
        var artworkFolder: URL?
        var playlists: [Playlist] = []
        var onAddToPlaylist: ([String], String) -> Void = { _, _ in }
        var currentPlaylistID: String?
        var onRemoveFromPlaylist: ([String], String) -> Void = { _, _ in }
        var onReorderPlaylist: (([String], Int) -> Void)? = nil
        var onSelectionChange: ([String]) -> Void = { _ in }
        /// Kept for the same call as on macOS; WinUI has no sorting to reset and replaces its items.
        var viewKey = ""
        var sortScope = ""
        var listKind: TrackListKind = .allSongs
        /// nil hides the favorite mark. Rows are one line of text for now, so the mark can't be
        /// clicked here yet: the title bar's Favorite buttons do it.
        var onToggleFavorite: (([String], Bool) -> Void)?
        var subscriptionPlaylistID: String? = nil
        var subscriptionStates: [String: SubscribedTrackState] = [:]
        var subscriptionRevision: Int = 0
        var onRetrySubscribedTrack: ((String, String) -> Void)? = nil
        var removeTitle = "Remove from Playlist"

        func makeCoordinator() -> Coordinator { Coordinator() }

        func makeWinUIElement(context: Context) -> WinUI.Grid {
            let coordinator = context.coordinator
            let root = WinUI.Grid()
            for height in [GridLength(value: 0, gridUnitType: .auto), GridLength(value: 1, gridUnitType: .star)] {
                let row = RowDefinition()
                row.height = height
                root.rowDefinitions.append(row)
            }
            let header = Self.rowGrid()
            for (i, column) in columns.enumerated() {
                (header.children.getAt(UInt32(i)) as? TextBlock)?.text = column.title
            }
            header.padding = Thickness(left: 12, top: 6, right: 12, bottom: 6)
            WinUI.Grid.setRow(header, 0)
            // Right-click anywhere on the header: one checked item per column. The transparent
            // background makes the empty parts of the header take the click too.
            let clear = SolidColorBrush()
            clear.color = UWP.Color(a: 0, r: 0, g: 0, b: 0)
            header.background = clear
            let flyout = MenuFlyout()
            for column in columns where column.id != "favorite" {
                let item = ToggleMenuFlyoutItem()
                item.text = column.menuTitle
                item.isEnabled = !column.locked
                let id = column.id
                item.click.addHandler { [weak coordinator] _, _ in
                    MainActor.assumeIsolated {
                        let kind = coordinator?.listKind ?? .allSongs
                        ListAppearance.shared.setColumn(id, hidden: !ListAppearance.shared.hiddenColumns(for: kind).contains(id), for: kind)
                    }
                }
                flyout.items.append(item)
                coordinator.columnItems.append(item)
            }
            header.contextFlyout = flyout
            coordinator.header = header
            coordinator.applyColumns()
            ListAppearance.shared.observe(coordinator) { [weak coordinator] in
                coordinator?.applyColumns()
                coordinator?.showRows()
            }

            let list = WinUI.ListView()
            list.selectionMode = .extended
            list.containerContentChanging.addHandler { [weak coordinator] _, args in
                MainActor.assumeIsolated {
                    guard let c = coordinator, let args, !args.inRecycleQueue,
                          c.rows.indices.contains(Int(args.itemIndex)) else { return }
                    let row = c.rows[Int(args.itemIndex)]
                    let grid = Self.rowGrid()
                    grid.padding = Thickness(left: 12, top: 6, right: 12, bottom: 6)
                    Self.applyColumns(to: grid)
                    for (index, column) in columns.enumerated() {
                        if column.id == "status", let key = row.subscriptionKey, let state = c.subscriptionStates[key] {
                            (grid.children.getAt(UInt32(index)) as? TextBlock)?.text = subscriptionStatusPresentation(for: state).text
                        } else {
                            let value = row[keyPath: column.value]
                            (grid.children.getAt(UInt32(index)) as? TextBlock)?.text = index == titleColumn ? c.favoritePrefix(row) + value : value
                        }
                    }
                    if let folder = c.artworkFolder, let key = row.artworkKey,
                       let title = grid.children.getAt(1) as? TextBlock {
                        title.margin = Thickness(left: 42, top: 0, right: 0, bottom: 0)
                        let cover = WinUI.Image(); cover.width = 32; cover.height = 32
                        cover.horizontalAlignment = .left
                        let bitmap = BitmapImage(WindowsFoundation.Uri(folder.appendingPathComponent(key + ".jpg").absoluteString))
                        bitmap.decodePixelWidth = 64; cover.source = bitmap
                        WinUI.Grid.setColumn(cover, 1); grid.children.append(cover)
                    }
                    args.itemContainer.content = grid
                    args.itemContainer.horizontalContentAlignment = .stretch
                    args.handled = true
                }
            }
            list.canDragItems = true
            list.selectionChanged.addHandler { [weak coordinator, weak list] _, _ in
                guard let coordinator, let list else { return }
                MainActor.assumeIsolated {
                    guard coordinator.isActive else { return }
                    var ids: [String] = []
                    for index in 0..<list.selectedRanges.size {
                        guard let range = list.selectedRanges.getAt(index), range.firstIndex >= 0,
                              Int(range.firstIndex) < coordinator.rows.count else { continue }
                        let end = min(Int(range.lastIndex), coordinator.rows.count - 1)
                        if end >= Int(range.firstIndex) { ids.append(contentsOf: coordinator.rows[Int(range.firstIndex)...end].map(\.id)) }
                    }
                    coordinator.onSelectionChange(ids)
                }
            }
            list.doubleTapped.addHandler { [weak coordinator, weak list] _, _ in
                MainActor.assumeIsolated {
                    guard let c = coordinator, c.isActive, let list, c.rows.indices.contains(Int(list.selectedIndex)) else { return }
                    c.onPlay(c.rows[Int(list.selectedIndex)], c.rows)
                }
            }
            list.dragItemsStarting.addHandler { [weak coordinator, weak list] _, args in
                guard let coordinator, let list, let args else { return }
                MainActor.assumeIsolated {
                    guard coordinator.isActive else { args.cancel = true; return }
                    var ids: [String] = []
                    for index in 0..<list.selectedRanges.size {
                        guard let range = list.selectedRanges.getAt(index), range.firstIndex >= 0,
                              Int(range.firstIndex) < coordinator.rows.count else { continue }
                        let end = min(Int(range.lastIndex), coordinator.rows.count - 1)
                        if end >= Int(range.firstIndex) {
                            ids.append(contentsOf: coordinator.rows[Int(range.firstIndex)...end].filter { $0.path != nil }.map(\.id))
                        }
                    }
                    guard let payload = TrackDrag.begin(ids) else { args.cancel = true; return }
                    do { try args.data.setText(payload) } catch { TrackDrag.end(); args.cancel = true; return }
                    args.data.properties.title = "\(ids.count) songs"
                    args.data.requestedOperation = .copy
                }
            }
            list.dragItemsCompleted.addHandler { _, _ in MainActor.assumeIsolated { TrackDrag.end() } }
            // Interim: rows use WinUI's default item rendering (a string per row, virtualized).
            // Filling our own column grid into the containers left the rows blank (see the
            // project card); until that's solved, one readable line per song.
            WinUI.Grid.setRow(list, 1)
            coordinator.list = list
            root.children.append(header)
            root.children.append(list)
            return root
        }

        func updateWinUIElement(_ root: WinUI.Grid, context: Context) {
            let coordinator = context.coordinator
            if coordinator.isActive && !isActive { TrackDrag.end() }
            coordinator.isActive = isActive
            coordinator.onPlay = onPlay
            coordinator.onSelectionChange = onSelectionChange
            coordinator.artworkFolder = artworkFolder
            let favoritesChanged = coordinator.showsFavorites != (onToggleFavorite != nil)
            let subChanged = coordinator.subscriptionPlaylistID != subscriptionPlaylistID
            let subRevChanged = coordinator.subscriptionRevision != subscriptionRevision
            let listKindChanged = coordinator.listKind != listKind
            coordinator.listKind = listKind
            coordinator.showsFavorites = onToggleFavorite != nil
            coordinator.subscriptionPlaylistID = subscriptionPlaylistID
            coordinator.subscriptionStates = subscriptionStates
            coordinator.subscriptionRevision = subscriptionRevision
            coordinator.onRetrySubscribedTrack = onRetrySubscribedTrack
            root.visibility = isActive ? .visible : .collapsed
            root.isHitTestVisible = isActive
            if subChanged || listKindChanged { coordinator.applyColumns() }
            guard let rows, !coordinator.rows.sameStorage(as: rows) else {
                if favoritesChanged || subRevChanged { coordinator.showRows() }
                return
            }
            coordinator.rows = rows
            coordinator.showRows()
        }

        func sizeThatFits(_ proposal: ProposedViewSize, winUIElement: WinUI.Grid, context: Context) -> ViewSize {
            ViewSize(proposal.width ?? 600, proposal.height ?? 400)
        }

        /// A row: one TextBlock per column, fixed or star widths like the other platforms.
        static func rowGrid() -> WinUI.Grid {
            let grid = WinUI.Grid()
            grid.columnSpacing = 8
            for (i, column) in columns.enumerated() {
                let definition = ColumnDefinition()
                definition.width =
                    column.width >= 1
                    ? GridLength(value: column.width, gridUnitType: .pixel)
                    : GridLength(value: column.width, gridUnitType: .star)
                grid.columnDefinitions.append(definition)
                let text = TextBlock()
                text.textTrimming = .characterEllipsis
                WinUI.Grid.setColumn(text, Int32(i))
                grid.children.append(text)
            }
            return grid
        }

        /// Collapses the hidden columns of a header or row grid: no width, no text.
        @MainActor static func applyColumns(to grid: WinUI.Grid, showStatus: Bool = false, listKind: TrackListKind = .allSongs) {
            let hidden = ListAppearance.shared.hiddenColumns(for: listKind)
            for (index, column) in columns.enumerated() {
                let visible = column.id == "status" ? showStatus : column.id == "favorite" ? false : (column.locked || !hidden.contains(column.id))
                guard let definition = grid.columnDefinitions.getAt(UInt32(index)) else { continue }
                definition.width = !visible ? GridLength(value: 0, gridUnitType: .pixel)
                    : column.width >= 1 ? GridLength(value: column.width, gridUnitType: .pixel)
                    : GridLength(value: column.width, gridUnitType: .star)
                (grid.children.getAt(UInt32(index)) as? TextBlock)?.visibility = visible ? .visible : .collapsed
            }
        }

        final class Coordinator {
            var showsFavorites = false
            var listKind: TrackListKind = .allSongs
            var subscriptionPlaylistID: String?
            var subscriptionStates: [String: SubscribedTrackState] = [:]
            var subscriptionRevision = 0
            var onRetrySubscribedTrack: ((String, String) -> Void)?
            var header: WinUI.Grid?
            /// The header menu's items, in the order of `trackColumns`.
            var columnItems: [ToggleMenuFlyoutItem] = []

            @MainActor func applyColumns() {
                let hidden = ListAppearance.shared.hiddenColumns(for: listKind)
                let showStatus = subscriptionPlaylistID != nil
                let menuColumns = columns.filter { $0.id != "favorite" }
                for (index, column) in menuColumns.enumerated() where columnItems.indices.contains(index) {
                    columnItems[index].isChecked = column.id == "status" ? showStatus : (column.locked || !hidden.contains(column.id))
                }
                if let header { TrackTable.applyColumns(to: header, showStatus: showStatus, listKind: listKind) }
            }

            /// "♥  " or "★  " before a favorite's title, in the icon chosen in Settings.
            @MainActor func favoritePrefix(_ row: TrackRow) -> String {
                showsFavorites && ListAppearance.shared.isFavorite(row) ? ListAppearance.shared.favoriteIcon.filledCharacter + "  " : ""
            }

            /// One line per row, made of the visible columns after the title (the track number is
            /// left to the header). itemsSource rejects the Swift-backed vector (XAML wants a
            /// bindable collection), so the items go in one by one.
            @MainActor func showRows() {
                guard let items = list?.items else { return }
                let hidden = ListAppearance.shared.hiddenColumns(for: listKind)
                let showStatus = subscriptionPlaylistID != nil
                let shown = columns.filter {
                    $0.id != "number" && $0.id != "favorite" && ($0.id == "status" ? showStatus : ($0.locked || !hidden.contains($0.id)))
                }
                items.clear()
                for row in rows {
                    let parts = shown.map { col -> String in
                        if col.id == "status", let key = row.subscriptionKey, let state = subscriptionStates[key] {
                            return subscriptionStatusPresentation(for: state).text
                        }
                        return row[keyPath: col.value]
                    }
                    items.append(favoritePrefix(row) + parts.filter { !$0.isEmpty }.joined(separator: "   —   "))
                }
            }

            var rows: [TrackRow] = []
            var list: WinUI.ListView?
            var artworkFolder: URL?
            var onPlay: (TrackRow, [TrackRow]) -> Void = { _, _ in }
            var onSelectionChange: ([String]) -> Void = { _ in }
            var isActive = true
        }
    }

#else
    struct TrackTable: View {
        /// Not kept when nil yet: the generic Table rebuilds anyway.
        var rows: [TrackRow]?
        var isActive = true
        var viewKey = ""
        var sortScope = ""
        var listKind: TrackListKind = .allSongs
        var onToggleFavorite: (([String], Bool) -> Void)?
        var subscriptionPlaylistID: String? = nil
        var subscriptionStates: [String: SubscribedTrackState] = [:]
        var subscriptionRevision: Int = 0
        var onRetrySubscribedTrack: ((String, String) -> Void)? = nil
        var removeTitle = "Remove from Playlist"

        var body: some View {
            Table(rows ?? []) {
                TableColumn(columns[0].title, value: columns[0].value)
                TableColumn(columns[1].title, value: columns[1].value)
                TableColumn(columns[2].title, value: columns[2].value)
                TableColumn(columns[3].title, value: columns[3].value)
                TableColumn(columns[4].title, value: columns[4].value)
                TableColumn(columns[5].title, value: columns[5].value)
            }
        }
    }
#endif

#if !canImport(AppKitBackend)
    /// The content background of macOS (`controlBackgroundColor`); the native one follows the
    /// system on macOS.
    struct WindowBackground: View {
        var body: some View {
            Color.adaptive(light: Color(white: 1, opacity: 0.50), dark: Color(white: 0, opacity: 0.50))
        }
    }
#endif

#if canImport(AppKitBackend)
@MainActor enum NativePlaybackReveal {
    static weak var active: TrackTable.Coordinator?
    enum Kind { case table, artist, album }
    private static var kind: Kind = .table
    private static var pending: String?
    static func request(_ id: String, kind: Kind = .table) { pending = id; self.kind = kind }
    static func applyArtist(_ coordinator: ArtistTrackList.Coordinator) {
        guard kind == .artist, let id = pending, let table = coordinator.table,
              let index = coordinator.entries.firstIndex(where: { if case .song(let row) = $0 { return row.id == id }; return false }) else { return }
        pending = nil
        table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        coordinator.syncSelectionCards()
        table.window?.makeFirstResponder(table)
        table.layoutSubtreeIfNeeded()
        if let scroll = table.enclosingScrollView {
            let rowRect = table.rect(ofRow: index)
            let visible = scroll.contentView.bounds
            let topInset = scroll.contentInsets.top
            if rowRect.minY < visible.minY + topInset {
                scroll.contentView.scroll(to: NSPoint(x: visible.minX, y: rowRect.minY - topInset - 8))
                scroll.reflectScrolledClipView(scroll.contentView)
            } else if rowRect.maxY > visible.maxY {
                scroll.contentView.scroll(to: NSPoint(x: visible.minX, y: rowRect.maxY - visible.height + 12))
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        } else {
            table.scrollRowToVisible(index)
        }
    }
    static var pendingAlbumID: String? { kind == .album ? pending : nil }
    static func completeAlbum() { if kind == .album { pending = nil } }
    static func apply() {
        guard kind == .table, let id = pending, let active, active.isActive, let table = active.table,
              let index = active.rows.firstIndex(where: { $0.id == id }) else { return }
        pending = nil
        table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        table.window?.makeFirstResponder(table)
        table.scrollRowToVisible(index)
    }
}
#endif
