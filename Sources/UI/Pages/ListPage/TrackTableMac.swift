#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import Foundation
import MacTheme
import MediaKit
import SubscriptionKit
import SwiftCrossUI

struct TrackTable: NSViewRepresentable {
    /// nil keeps the rows already shown.
    var rows: [TrackRow]?
    var isActive = true
    var onPlay: (TrackRow, [TrackRow]) -> Void = { _, _ in }
    var artworkFolder: URL?
    var playlists: [PlaylistInfo] = []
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
    var trackControls: TrackControls? = nil
    /// nil hides the favorite icon (lists of things that can't be favorites).
    var onToggleFavorite: (([String], Bool) -> Void)?
    /// Set on subscribed playlists, whose songs are known by their place there.
    var subscriptionPlaylistID: String? = nil
    /// The row menu's removal command (the iPod's Music tab deletes rather than removes).
    var removeTitle = "Remove from Playlist"

    func makeCoordinator() -> Coordinator { Coordinator() }

    /// When columns move, AppKit slides the cells to their new places while the titles jump there.
    /// In `change`, both land together.
    @MainActor static func withoutColumnSlides(_ change: () -> Void) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false
            change()
        }
    }

    static func configure(_ table: MusicTrackTable) {
        if #available(macOS 11, *) { table.style = .inset }
        table.intercellSpacing.width = TrackTableGeometry.spacing
        table.backgroundColor = .clear
        table.usesAlternatingRowBackgroundColors = false
        table.gridStyleMask = []
        table.rowHeight = 42
        table.allowsMultipleSelection = true
        // The header moves columns itself (`TranslucentHeaderView`): AppKit's drag knows neither our titles nor Escape.
        table.allowsColumnReordering = false
        table.allowsColumnResizing = true
        table.wantsLayer = true
        table.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        table.registerForDraggedTypes([.string])
        table.columnAutoresizingStyle = .noColumnAutoresizing
        for (i, column) in columns.enumerated() {
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("\(i)"))
            c.title = column.title
            c.resizingMask = column.sortKind == nil && i != syncColumn ? [] : .userResizingMask
            c.minWidth = 0
            if i == syncColumn {
                c.minWidth = TrackTableGeometry.syncWidthRange.lowerBound
                c.maxWidth = TrackTableGeometry.syncWidthRange.upperBound
            } else if i == favoriteColumn {
                c.minWidth = column.width
                c.maxWidth = column.width
            }
            c.width = column.width >= 1 ? column.width : 150
            table.addTableColumn(c)
        }
        table.headerView = TranslucentHeaderView(frame: NSRect(x: 0, y: 0, width: 0, height: TrackTableGeometry.headerHeight + TrackTableGeometry.underHeader))
    }

    func makeNSView(context: Context) -> UnderToolbarHost {
        let table = MusicTrackTable()
        table.coordinator = context.coordinator
        table.target = context.coordinator
        table.doubleAction = #selector(Coordinator.playSelected(_:))
        Self.configure(table)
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
        AppModel.shared.appearance.didChange.observe(context.coordinator) { [weak coordinator = context.coordinator] in
            coordinator?.appearanceChanged()
        }
        AppModel.shared.devices.selection.didChange.observe(context.coordinator) { [weak coordinator = context.coordinator] in
            coordinator?.syncSelectionChanged()
        }

        let scroll = TrackScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        scroll.contentView.postsBoundsChangedNotifications = true
        context.coordinator.scrolling = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main
        ) { [weak table] _ in
            MainActor.assumeIsolated {
                guard let table else { return }
                table.coordinator?.reveal.scrolled(table)
                table.listScrolled()
            }
        }
        context.coordinator.resting = NotificationCenter.default.addObserver(
            forName: NSScrollView.didEndLiveScrollNotification, object: scroll, queue: .main
        ) { [weak table] _ in MainActor.assumeIsolated { if let table { table.coordinator?.reveal.rested(table) } } }
        return UnderToolbarHost(scroll)
    }

    func updateNSView(_ host: UnderToolbarHost, context: Context) {
        let scroll = host.scroll
        host.refresh()
        let coordinator = context.coordinator
        coordinator.updateBar(in: host, kind: listKind, controls: trackControls)
        guard isActive else {
            coordinator.suspend(in: scroll)
            return
        }
        NativePlaybackReveal.active = coordinator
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
        let listKindChanged = coordinator.listKind != listKind
        coordinator.listKind = listKind
        coordinator.subscriptionPlaylistID = subscriptionPlaylistID
        coordinator.removeTitle = removeTitle
        guard let table = scroll.documentView as? NSTableView else { return }
        coordinator.reconcile(rows, in: table, key: viewKey, scope: sortScope,
                              columnsChanged: listKindChanged || favoritesChanged)
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
        weak var table: NSTableView?
        var scrolling: NSObjectProtocol?
        var resting: NSObjectProtocol?
        deinit { for observer in [scrolling, resting] { observer.map(NotificationCenter.default.removeObserver) } }
        var viewKey = ""
        var sortScope = ""
        var listKind: TrackListKind = .allSongs
        var showsFavorites = false
        var onToggleFavorite: (([String], Bool) -> Void)?
        var rows: [TrackRow] = []
        var sourceRows: [TrackRow] = []
        let reveal = TrackRowReveal()
        var isActive = true
        var onPlay: (TrackRow, [TrackRow]) -> Void = { _, _ in }
        var artworkFolder: URL?
        var showsArtwork = true
        var playlists: [PlaylistInfo] = []
        var onAddToPlaylist: ([String], String) -> Void = { _, _ in }
        var currentPlaylistID: String?
        var onRemoveFromPlaylist: ([String], String) -> Void = { _, _ in }
        var onReorderPlaylist: (([String], Int) -> Void)?
        var onSelectionChange: ([String]) -> Void = { _ in }
        var subscriptionPlaylistID: String?
        var removeTitle = "Remove from Playlist"
        private var canReorderPlaylist: Bool {
            isActive && currentPlaylistID != nil && !sort.isSorted && onReorderPlaylist != nil
        }
        func tableViewSelectionDidChange(_ notification: Notification) {
            guard isActive, !restoringSelection, let table = notification.object as? NSTableView else { return }
            syncSelectionCards(in: table)
            publishSelection(in: table)
        }
        private func publishSelection(in table: NSTableView) {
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
            let favorite = targets.contains { !AppModel.shared.appearance.isFavorite($0) }
            onToggleFavorite(targets.map(\.id), favorite)
        }

        private var showsSyncCheckboxes: Bool {
            listKind.supportsSyncSelection
        }

        func toggleSync(row: Int) {
            guard isActive, let table, showsSyncCheckboxes, rows.indices.contains(row) else { return }
            let selected = table.selectedRowIndexes
            let targets = (selected.contains(row) ? selected : IndexSet(integer: row))
                .compactMap { rows.indices.contains($0) && rows[$0].path != nil ? rows[$0].id : nil }
            guard !targets.isEmpty else { return }
            let shouldInclude = targets.contains { !AppModel.shared.devices.selection.isIncluded(trackID: $0) }
            AppModel.shared.devices.selection.setIncluded(shouldInclude, trackIDs: targets)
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
            guard isActive else { refreshCells = true; return }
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

        /// The favorite icon, a pending favorite or the visible columns changed.
        func appearanceChanged() {
            guard isActive else { refreshCells = true; return }
            applyColumns()
            reloadFavoriteCells()
        }

        // MARK: Columns

        /// Orders, shows and hides the native columns; no reload, so the scroll position stays.
        func applyColumns(deferReload: Bool = false) {
            guard let table else { return }
            let hidden = AppModel.shared.appearance.hiddenColumns(for: listKind)
            var changed = false
            for (place, id) in AppModel.shared.appearance.columnOrder(for: listKind).enumerated() {
                guard let current = table.tableColumns.firstIndex(where: { $0.trackSpec?.id == id }), current != place,
                      table.tableColumns.indices.contains(place) else { continue }
                table.moveColumn(current, toColumn: place)
                changed = true
            }
            for column in table.tableColumns {
                guard let index = Int(column.identifier.rawValue), columns.indices.contains(index) else { continue }
                let hide = !columns[index].isVisible(hidden: hidden, favorites: showsFavorites, sync: showsSyncCheckboxes)
                if column.isHidden != hide { column.isHidden = hide; changed = true }
            }
            let widths = AppModel.shared.appearance.columnWidths(for: listKind)
            guard changed || widths != columnWidths else { return }
            columnWidths = widths
            // Sorted on a column that just went away: back to the list's own order.
            if let sortColumn = sort.column,
               table.tableColumns.first(where: { $0.identifier.rawValue == "\(sortColumn)" })?.isHidden == true {
                resetSort(in: table, deferReload: deferReload)
            }
            table.enclosingScrollView?.tile()
        }

        private(set) var columnWidths: [String: Double] = [:]

        func saveWidths(_ widths: [String: Double]) {
            columnWidths = widths
            AppModel.shared.appearance.setColumnWidths(widths, for: listKind)
        }

        func tableViewColumnDidMove(_ notification: Notification) {
            // Moving Title to or from the first slot can change its inset without changing its width.
            table?.enumerateAvailableRowViews { row, _ in
                for case let cell as CenteredTrackCell in row.subviews where cell.lead != nil {
                    cell.needsLayout = true
                }
            }
        }

        func tableViewColumnDidResize(_ notification: Notification) {
            guard let table = table as? MusicTrackTable, let index = table.headerView?.resizedColumn,
                  table.tableColumns.indices.contains(index),
                  let scroll = table.enclosingScrollView as? TrackScrollView else { return }
            let column = table.tableColumns[index]
            scroll.fit(table, resizing: column, to: column.width)
        }

        private func displayedValue(_ row: TrackRow, in column: TrackColumn) -> String {
            let value = row[keyPath: column.value]
            guard column.id == "title", !showsFavorites, row.isFavorite else { return value }
            return AppModel.shared.appearance.favoriteIcon.filledCharacter + "  " + value
        }

        private func measuredWidth(_ column: NSTableColumn) -> CGFloat {
            guard let spec = column.trackSpec, spec.sortKind != nil else { return column.width }
            let limits = spec.layoutColumn.limits
            let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
            let header = column.headerCell.font ?? font
            let heading = (column.title as NSString).size(withAttributes: [.font: header]).width
            let index = table?.column(withIdentifier: column.identifier) ?? -1
            let insets = CenteredTrackCell.labelInsets(in: table, column: index, artwork: spec.id == "title" && showsArtwork)
            // Intrinsic size includes NSTextField's own text insets and uses the cell's font.
            let label = CenteredTrackCell().label
            var widest = max(limits.lowerBound, heading + TrackTableGeometry.headerPadding * 2)
            // Sample the whole list evenly, including both ends. Shape only the longest strings.
            let count = min(rows.count, 96)
            let sample = (0..<count).map { i in
                let row = rows[i * (rows.count - 1) / max(1, count - 1)]
                return String(displayedValue(row, in: spec).prefix(256))
            }
            for value in sample.sorted(by: { $0.utf16.count > $1.utf16.count }).prefix(12) {
                label.stringValue = value
                widest = max(widest, label.intrinsicContentSize.width + insets.left + insets.right)
            }
            return min(ceil(widest), limits.upperBound, 800)
        }

        func tableView(_ tableView: NSTableView, sizeToFitWidthOfColumn index: Int) -> CGFloat {
            let column = tableView.tableColumns[index]
            guard let table = tableView as? MusicTrackTable, let scroll = table.enclosingScrollView as? TrackScrollView,
                  column.trackSpec?.sortKind != nil || column.trackSpec?.id == "sync" else { return column.width }
            scroll.fit(table, resizing: column, to: column.trackSpec?.id == "sync" ? TrackTableGeometry.controlSize : measuredWidth(column))
            scroll.finishResize()
            return column.width
        }

        @objc private func autoSize(_ sender: NSMenuItem) {
            guard let table = table as? MusicTrackTable, let scroll = table.enclosingScrollView as? TrackScrollView else { return }
            if let column = sender.representedObject as? NSTableColumn {
                scroll.fit(table, resizing: column, to: measuredWidth(column))
            } else {
                scroll.fit(table, measure: { self.measuredWidth($0) })
            }
            scroll.finishResize()
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            let hidden = AppModel.shared.appearance.hiddenColumns(for: listKind)
            let column = (table?.headerView as? TranslucentHeaderView)?.menuColumn
            for entry in TrackHeaderItem.menu(column: column?.trackSpec, hidden: hidden, kind: listKind) {
                let item: NSMenuItem
                switch entry {
                case let .size(title, enabled):
                    item = NSMenuItem(title: title, action: #selector(autoSize(_:)), keyEquivalent: "")
                    item.representedObject = column
                    item.isEnabled = enabled
                case let .sizeAll(title):
                    item = NSMenuItem(title: title, action: #selector(autoSize(_:)), keyEquivalent: "")
                case .separator:
                    menu.addItem(.separator())
                    continue
                case let .toggle(id, title, checked, enabled):
                    item = NSMenuItem(title: title, action: #selector(toggleColumn(_:)), keyEquivalent: "")
                    item.representedObject = id
                    item.state = checked ? .on : .off
                    item.isEnabled = enabled
                case .restoreDefaults:
                    item = NSMenuItem(title: "Restore Default Columns", action: #selector(restoreDefaultColumns(_:)), keyEquivalent: "")
                }
                item.target = self
                menu.addItem(item)
            }
        }

        @objc private func restoreDefaultColumns(_ sender: NSMenuItem) {
            AppModel.shared.appearance.restoreDefaultColumns(for: listKind)
        }

        @objc private func toggleColumn(_ sender: NSMenuItem) {
            guard let id = sender.representedObject as? String else { return }
            let appearance = AppModel.shared.appearance
            if sender.state == .on {
                appearance.setColumn(id, hidden: true, for: listKind)
            } else {
                let clicked = (table?.headerView as? TranslucentHeaderView)?.menuColumn
                TrackTable.withoutColumnSlides {
                    if appearance.insertColumn(id, before: clicked?.trackSpec?.id, for: listKind) { revealColumn(id) }
                }
            }
        }

        /// The column the user just added: its title and cells move as one, the others are simply in their new place.
        private func revealColumn(_ id: String) {
            guard let table, let index = table.tableColumns.firstIndex(where: { $0.trackSpec?.id == id }) else { return }
            table.layoutSubtreeIfNeeded()
            let header = table.headerView as? TranslucentHeaderView
            header?.placeTitles()
            var views = [header?.titleView(of: table.tableColumns[index])]
            table.enumerateAvailableRowViews { row, _ in
                views.append(row.view(atColumn: index) as? NSView)
                // A slide left over from hiding a column just before.
                for cell in row.subviews { for key in ["position", "bounds"] { cell.layer?.removeAnimation(forKey: key) } }
            }
            for view in views.compactMap({ $0 }) { RevealMac.play(on: view) }
        }

        private func resetSort(in table: NSTableView, deferReload: Bool = false) {
            guard sort.isSorted else { return }
            sort.reset()
            updateHeaderTitles(in: table)
            if deferReload { invalidateSort() } else { applySort(in: table) }
        }
        /// Build the menu from the live headers so a click needs no extra render.
        func updateBar(in host: UnderToolbarHost, kind: TrackListKind, controls: TrackControls?) {
            if kind.showsListControls, let empty = controls?.empty {
                let cover = host.emptyCover as? GridEmptyCover ?? GridEmptyCover()
                cover.content = empty
                host.emptyCover = cover
            } else {
                host.emptyCover = nil
            }
            guard kind.showsListControls, let controls else {
                (table?.headerView as? TranslucentHeaderView)?.sectionControls = nil
                host.headerBar = nil
                host.headerBarHeight = 0
                host.onPlaceHeader = nil
                return
            }
            guard let header = table?.headerView as? TranslucentHeaderView else { return }
            let view = header.sectionControls ?? SectionControlsMac()
            if header.sectionControls !== view {
                header.sectionControls = view
                host.needsLayout = true
            }
            host.headerBar = nil
            host.headerBarHeight = 0
            host.onPlaceHeader = nil
            view.show(controls.section)
            view.menuButton.options.favoritesOnly = controls.favoritesOnly
            view.menuButton.trackItems = { [weak self] in
                guard let self, let table else { return [] }
                let visible = table.tableColumns.compactMap { $0.isHidden ? nil : Int($0.identifier.rawValue) }
                return AlbumBrowserMenu.trackItems(kind: kind, favoritesOnly: controls.favoritesOnly,
                                                   sort: sort, visible: Set(visible))
            }
            view.menuButton.onChoice = { [weak self] choice in
                guard let self, let table, listKind == kind else { return }
                if choice == .onlyFavorites || choice == .showAll {
                    controls.onFavorites(choice == .onlyFavorites)
                } else {
                    sort.apply(choice)
                    updateHeaderTitles(in: table)
                    applySort(in: table)
                }
            }
        }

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
        private enum SortState { case ready, sorting, invalidated }
        private var sortState = SortState.ready
        private var refreshCells = false
        private var restoringSelection = false
        /// Keep IDs across successive filter edits, even while the previous sort is in flight.
        private var pendingSelection: Set<String>?

        private func invalidateSort() {
            sortRevision += 1
            sortState = .invalidated
        }

        func suspend(in scroll: NSScrollView) {
            if sortState == .sorting { invalidateSort() }
            reveal.beginVisit()
            setActive(false, in: scroll)
        }

        func reconcile(_ source: [TrackRow]?, in table: NSTableView, key: String, scope: String, columnsChanged: Bool) {
            let sameList = viewKey == key
            viewKey = key
            if !sameList { reveal.beginVisit() }
            refreshCells = refreshCells || columnsChanged
            if refreshCells {
                applyColumns(deferReload: true)
            }
            if sortScope != scope {
                sortScope = scope
                resetSort(in: table, deferReload: true)
            }
            if let source, !sameList || !sourceRows.sameStorage(as: source) {
                if !sameList || sourceRows != source {
                    setRows(source, in: table, keepSelection: sameList)
                    return
                }
                sourceRows = source
            }
            switch sortState {
            case .invalidated: applySort(in: table)
            case .sorting: break // Only the current sort may restore interaction and reveal a row.
            case .ready:
                finishUpdate(in: table, publish: !isActive && sameList && !table.selectedRowIndexes.isEmpty)
            }
        }

        /// A hidden table stays inaccessible until its current filter and sort have both landed.
        func setRows(_ source: [TrackRow], in table: NSTableView, keepSelection: Bool = false) {
            pendingSelection = keepSelection ? (pendingSelection ?? selectedIDs(in: table)) : []
            sourceRows = source
            if sort.isSorted, let scroll = table.enclosingScrollView { setActive(false, in: scroll) }
            applySort(in: table)
        }

        private func install(_ updated: [TrackRow], in table: NSTableView) {
            let selected = pendingSelection ?? selectedIDs(in: table)
            pendingSelection = nil
            restoringSelection = true
            rows = updated
            reveal.install(updated)
            refreshCells = false // A full reload already reads the latest favorites and sync state.
            table.reloadData()
            select(selected, in: table)
            restoringSelection = false
            finishUpdate(in: table, publish: true)
        }

        private func finishUpdate(in table: NSTableView, publish: Bool) {
            if !isActive, let scroll = table.enclosingScrollView { setActive(true, in: scroll) }
            if refreshCells {
                refreshCells = false
                reloadFavoriteCells()
                reloadSyncCells()
            }
            if NativePlaybackReveal.active === self {
                // A reveal can change the selection synchronously. Publish only its final value.
                restoringSelection = publish
                NativePlaybackReveal.apply()
                restoringSelection = false
            }
            reveal.settle(table)
            if publish {
                syncSelectionCards(in: table)
                publishSelection(in: table)
            }
        }

        /// Every other song sits on a subtle translucent rounded card over the frosted surface.
        var cardRows = true
        /// Called when a row's view is made (a song scrolling into view): the Album page fades it in.
        var onRowAdded: ((NSTableRowView, Int) -> Void)?
        private static let rowViewID = NSUserInterfaceItemIdentifier("trackRow")
        private func syncSelectionCards(in table: NSTableView) {
            let selected = table.selectedRowIndexes
            table.enumerateAvailableRowViews { view, row in
                guard let rowView = view as? RoundedTrackRowView else { return }
                rowView.joinsAbove = row > 0 && selected.contains(row - 1)
                rowView.joinsBelow = selected.contains(row + 1)
            }
        }

        func tableView(_ tableView: NSTableView, didAdd rowView: NSTableRowView, forRow row: Int) {
            if let rowView = rowView as? RoundedTrackRowView {
                rowView.joinsAbove = row > 0 && tableView.selectedRowIndexes.contains(row - 1)
                rowView.joinsBelow = tableView.selectedRowIndexes.contains(row + 1)
                if let musicTable = tableView as? MusicTrackTable {
                    rowView.isHovered = row == musicTable.hoveredRow
                }
            }
            reveal.added(rowView, row: row)
            onRowAdded?(rowView, row)
        }
        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            let view = (tableView.makeView(withIdentifier: Self.rowViewID, owner: nil) as? RoundedTrackRowView) ?? {
                let v = RoundedTrackRowView()
                v.identifier = Self.rowViewID
                return v
            }()
            view.isCard = cardRows && row % 2 == 0
            view.joinsAbove = row > 0 && tableView.selectedRowIndexes.contains(row - 1)
            view.joinsBelow = tableView.selectedRowIndexes.contains(row + 1)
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

        func tableView(_ tableView: NSTableView, didClick tableColumn: NSTableColumn) {
            guard isActive, let index = Int(tableColumn.identifier.rawValue), columns.indices.contains(index), columns[index].sortKind != nil else { return }
            sort.clickHeader(index, inPlaylist: currentPlaylistID != nil)
            updateHeaderTitles(in: tableView)
            applySort(in: tableView)
        }

        private func applySort(in table: NSTableView) {
            sortRevision += 1
            let revision = sortRevision
            sortState = sort.isSorted ? .sorting : .ready
            let source = sourceRows
            guard let sortColumn = sort.column else { install(source, in: table); return }
            let spec = columns[sortColumn]
            let key = spec.value, number = spec.number, byteCount = spec.byteCount, date = spec.date
            guard let kind = spec.sortKind else { return }
            let sort = sort
            Task { [weak self, weak table] in
                let sorted = await Task.detached(priority: .userInitiated) {
                    sort.sorted(source, kind: kind, text: { $0[keyPath: key] },
                                date: { row in date.flatMap { row[keyPath: $0] } },
                                number: { row in
                                    if let number { return row[keyPath: number] }
                                    if let byteCount { return Int(clamping: row[keyPath: byteCount]) }
                                    return 0
                                })
                }.value
                guard let self, let table, self.sortRevision == revision else { return }
                // An observer may have marked columns dirty during the sort. If the
                // sorted column disappeared, install the filtered source in its own order.
                if self.refreshCells { self.applyColumns(deferReload: true) }
                self.sortState = .ready
                self.install(self.sort.isSorted ? sorted : source, in: table)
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
                let allSelectedIDs = indexes.compactMap { index -> String? in
                    guard rows.indices.contains(index) else { return nil }
                    return rows[index].subscriptionKey ?? rows[index].id
                }
                let reorderTargets = canReorderPlaylist ? (subscriptionPlaylistID != nil ? allSelectedIDs : downloadedIDs) : []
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
                    cell.favorite.updateContext(hovered: row == (tableView as? MusicTrackTable)?.hoveredRow,
                                                selected: tableView.selectedRowIndexes.contains(row))
                    cell.favorite.show(AppModel.shared.appearance.isFavorite(rowModel)) { [weak self, weak tableView, weak cell] in
                        guard let self, let tableView, let cell else { return }
                        self.toggleFavorite(row: tableView.row(for: cell))
                    }
                } else {
                    cell.favorite.clear()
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
                    let included = AppModel.shared.devices.selection.isIncluded(trackID: rowModel.id)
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
            let isTime = columns[index].id == "time"
            cell.label.alignment = isTime ? .right : .left
            cell.label.stringValue = displayedValue(rowModel, in: columns[index])
            cell.label.textColor = isUnavailable ? .secondaryLabelColor : .labelColor
            guard isTitle else { return cell }
            cell.table = tableView
            cell.setLyrics(rowModel.hasLyrics)
            cell.showCover(rowModel.artworkKey.flatMap { artworkFolder?.appendingPathComponent($0 + ".jpg", isDirectory: false) },
                           of: rowModel, isShown: showsArtwork)
            if let lead = cell.lead, let table = tableView as? MusicTrackTable {
                table.playing.show(rowModel, in: lead)
                lead.hovered = row == table.hoveredRow
            }
            return cell
        }
    }
}
#endif
