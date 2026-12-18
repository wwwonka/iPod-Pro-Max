#if canImport(WinUIBackend)
import AppLogic
import Foundation
import MediaKit
import SubscriptionKit
import SwiftCrossUI
import UWP
import WindowsFoundation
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
    var playlists: [PlaylistInfo] = []
    var onAddToPlaylist: ([String], String) -> Void = { _, _ in }
    var currentPlaylistID: String?
    var onRemoveFromPlaylist: ([String], String) -> Void = { _, _ in }
    var onReorderPlaylist: (([String], Int) -> Void)? = nil
    var onSelectionChange: ([String]) -> Void = { _ in }
    /// Kept for the same call as on macOS; WinUI has no sorting to reset and replaces its items.
    var viewKey = ""
    var sortScope = ""
    var listKind: TrackListKind = .allSongs
    var trackControls: TrackControls? = nil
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
                    AppModel.shared.appearance.setColumn(id, hidden: !AppModel.shared.appearance.hiddenColumns(for: kind).contains(id), for: kind)
                }
            }
            flyout.items.append(item)
            coordinator.columnItems.append(item)
        }
        header.contextFlyout = flyout
        coordinator.header = header
        coordinator.applyColumns()
        AppModel.shared.appearance.didChange.observe(coordinator) { [weak coordinator] in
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
        let hidden = AppModel.shared.appearance.hiddenColumns(for: listKind)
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
            let hidden = AppModel.shared.appearance.hiddenColumns(for: listKind)
            let showStatus = subscriptionPlaylistID != nil
            let menuColumns = columns.filter { $0.id != "favorite" }
            for (index, column) in menuColumns.enumerated() where columnItems.indices.contains(index) {
                columnItems[index].isChecked = column.id == "status" ? showStatus : (column.locked || !hidden.contains(column.id))
            }
            if let header { TrackTable.applyColumns(to: header, showStatus: showStatus, listKind: listKind) }
        }

        /// "♥  " or "★  " before a favorite's title, in the icon chosen in Settings.
        @MainActor func favoritePrefix(_ row: TrackRow) -> String {
            showsFavorites && AppModel.shared.appearance.isFavorite(row) ? AppModel.shared.appearance.favoriteIcon.filledCharacter + "  " : ""
        }

        /// One line per row, made of the visible columns after the title (the track number is
        /// left to the header). itemsSource rejects the Swift-backed vector (XAML wants a
        /// bindable collection), so the items go in one by one.
        @MainActor func showRows() {
            guard let items = list?.items else { return }
            let hidden = AppModel.shared.appearance.hiddenColumns(for: listKind)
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
#endif
