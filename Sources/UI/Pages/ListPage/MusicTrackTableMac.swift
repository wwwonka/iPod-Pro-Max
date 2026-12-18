#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import Foundation
import MacTheme

/// Translucent rounded card/selection row backed by the shared `SongCard`.
final class RoundedTrackRowView: NSTableRowView {
    private lazy var card = SongCard { [weak self] width in
        let inset: CGFloat = self?.fillsFullRow == true ? 0 : TrackTableGeometry.cardInset
        return (inset, width - inset)
    }
    var isCard = false { didSet { if isCard != oldValue { syncCardState() } } }
    var joinsAbove = false { didSet { if joinsAbove != oldValue { syncCardState() } } }
    var joinsBelow = false { didSet { if joinsBelow != oldValue { syncCardState() } } }
    var fillsFullRow = false {
        didSet {
            guard fillsFullRow != oldValue else { return }
            card.cornerRadius = fillsFullRow ? 0 : PageMetrics.cardRadius
            syncCardState()
            needsLayout = true
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        addSubview(card, positioned: .below, relativeTo: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        isHovered = false
        joinsAbove = false
        joinsBelow = false
        isCard = false
    }

    override var isSelected: Bool {
        didSet {
            if isSelected != oldValue {
                syncCardState()
                updateCells()
            }
        }
    }
    var isHovered = false {
        didSet {
            if isHovered != oldValue {
                syncCardState()
                updateCells()
            }
        }
    }
    override var isEmphasized: Bool {
        didSet {
            if isEmphasized != oldValue {
                syncCardState()
                updateCells()
            }
        }
    }

    private func syncCardState() {
        card.isCard = !fillsFullRow && isCard
        card.hovered = !fillsFullRow && isHovered
        card.selected = isSelected && selectionHighlightStyle != .none
        card.emphasized = isEmphasized
        card.joinsAbove = !fillsFullRow && joinsAbove
        card.joinsBelow = !fillsFullRow && joinsBelow
    }

    private func updateCells() {
        for view in subviews {
            if let syncCell = view as? SyncTrackCell {
                syncCell.updateContext(hovered: isHovered, selected: isSelected, emphasized: isEmphasized)
            }
            (view as? FavoriteTrackCell)?.favorite.updateContext(hovered: isHovered, selected: isSelected)
            (view as? CenteredTrackCell)?.lead?.hovered = isHovered
        }
    }
    override var selectionHighlightStyle: NSTableView.SelectionHighlightStyle {
        didSet { if selectionHighlightStyle != oldValue { syncCardState() } }
    }
    override func layout() {
        super.layout()
        if subviews.first !== card { addSubview(card, positioned: .below, relativeTo: nil) }
        card.frame = bounds
    }
    override func drawBackground(in dirtyRect: NSRect) {}
    override func drawSelection(in dirtyRect: NSRect) {}
}

class MusicTrackTable: NSTableView {
    override var isOpaque: Bool { false }
    override func drawBackground(inClipRect clipRect: NSRect) {}
    weak var coordinator: TrackTable.Coordinator?
    private(set) var hoveredRow = -1
    /// Marks what plays, in this table's own cells.
    private(set) lazy var playing = SongPlaybackFollower(self) { [weak self] in self?.lead(atRow: $0) }
    /// What each song's download button shows, and what a click on it does.
    var downloadPhase: (TrackRow) -> DownloadPhase? = { _ in nil }
    var onDownload: (TrackRow) -> Void = { _ in }

    /// A row's song and the start of its cell: here, the title column's cover.
    func lead(atRow row: Int) -> SongPlaybackFollower.Lead? {
        guard let rows = coordinator?.rows, rows.indices.contains(row) else { return nil }
        let column = column(withIdentifier: NSUserInterfaceItemIdentifier("\(titleColumn)"))
        guard column >= 0, let cell = view(atColumn: column, row: row, makeIfNecessary: false) as? CenteredTrackCell,
              let lead = cell.lead else { return nil }
        return (rows[row], lead)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        playing.windowChanged()
    }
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
        playing.refreshBars()
    }

    /// The rows moved under the pointer.
    func listScrolled() {
        guard let window else { return }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        setHoveredRow(window.isKeyWindow && visibleRect.contains(point) ? row(at: point) : -1)
        playing.refreshBars()
    }

    /// Plays this row's song, or pauses it if it is the one playing.
    private func playOrPause(_ row: Int) {
        guard let coordinator, coordinator.isActive, coordinator.rows.indices.contains(row) else { return }
        if AppModel.shared.playback.toggle(ifCurrentIn: [coordinator.rows[row]]) { return }
        coordinator.onPlay(coordinator.rows[row], coordinator.rows)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let clicked = row(at: point)
        if event.clickCount == 1, lead(atRow: clicked)?.lead.playContains(point, from: self) == true {
            playOrPause(clicked)
            return
        }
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

    private let rowMenu = SongRowMenu()
    override func menu(for event: NSEvent) -> NSMenu? {
        menuForRow(row(at: convert(event.locationInWindow, from: nil)))
    }
    func menuForRow(_ clicked: Int, targets: IndexSet? = nil) -> NSMenu? {
        guard let coordinator, coordinator.isActive, coordinator.rows.indices.contains(clicked) else { return nil }
        let clickedRow = coordinator.rows[clicked]
        let phase = clickedRow.path == nil ? downloadPhase(clickedRow) : nil
        if clickedRow.path == nil && phase == nil { return nil }
        if targets == nil, !selectedRowIndexes.contains(clicked) {
            selectRowIndexes(IndexSet(integer: clicked), byExtendingSelection: false)
        }
        let indexes = targets ?? selectedRowIndexes
        let rows = indexes.compactMap { coordinator.rows.indices.contains($0) ? coordinator.rows[$0] : nil }
        let choices = SongMenu.playlistChoices(coordinator.playlists, excluding: coordinator.currentPlaylistID) { id in
            AppModel.shared.subscriptions.playlists[id]?.sourceName
        }
        return rowMenu.make(
            songs: rows,
            playlists: choices,
            artworkFolder: coordinator.artworkFolder,
            context: .trackList(
                clicked: clickedRow,
                currentPlaylistID: coordinator.currentPlaylistID,
                removeTitle: coordinator.removeTitle,
                downloadPhase: phase
            ),
            actions: .init(
                play: { [weak self] _ in
                    guard let coordinator = self?.coordinator, let selectedRow = indexes.first,
                          coordinator.rows.indices.contains(selectedRow) else { return }
                    coordinator.onPlay(coordinator.rows[selectedRow], coordinator.rows)
                },
                addToPlaylist: { [weak self] ids, playlist in
                    self?.coordinator?.onAddToPlaylist(ids, playlist)
                },
                removeFromPlaylist: { [weak self] in self?.removeFromPlaylist(indexes) },
                download: { [weak self] stops in
                    guard let self, let rows = self.coordinator?.rows else { return }
                    for row in indexes where rows.indices.contains(row) && self.downloadPhase(rows[row])?.isUnderWay == stops {
                        self.onDownload(rows[row])
                    }
                },
                trackInfo: { [weak self] _ in self?.showTrackInfo(indexes) }
            )
        )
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

    private func removeFromPlaylist(_ targets: IndexSet? = nil) {
        guard let coordinator, let playlist = coordinator.currentPlaylistID else { return }
        let isSubscribed = coordinator.subscriptionPlaylistID != nil
        let ids = (targets ?? selectedRowIndexes).compactMap { row -> String? in
            guard coordinator.rows.indices.contains(row) else { return nil }
            // Use the per-position occurrence key on subscribed playlists so duplicate songs don't get bulk-deleted.
            return isSubscribed ? (coordinator.rows[row].subscriptionKey ?? coordinator.rows[row].id) : coordinator.rows[row].id
        }
        coordinator.onRemoveFromPlaylist(ids, playlist)
    }

    private func showTrackInfo(_ targets: IndexSet? = nil) {
        guard let coordinator, coordinator.isActive else { return }
        let indices = (targets ?? selectedRowIndexes).filter { coordinator.rows.indices.contains($0) }.sorted()
        guard !indices.isEmpty else { return }
        if indices.count == 1 {
            MetadataEditorController.shared.open(rows: coordinator.rows, index: indices[0])
        } else {
            MetadataEditorController.shared.open(rows: coordinator.rows, indices: indices)
        }
    }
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
        guard let first = table.tableColumns.firstIndex(where: { !$0.isHidden }),
              let last = table.tableColumns.lastIndex(where: { !$0.isHidden }) else { return }
        // AppKit includes the intercell gaps and extra .inset edge padding in column rects.
        let chrome = table.rect(ofColumn: first).minX + table.rect(ofColumn: last).maxX
            - shown.reduce(0) { $0 + $1.column.width }
        let available = max(0, contentView.bounds.width - chrome)
        let controls = shown.filter { $0.spec.sortKind == nil }.reduce(0) { $0 + $1.spec.width }
        let text = shown.filter { $0.spec.sortKind != nil }
        let budget = max(0, available - controls)
        let fixed = text.filter { $0.spec.width >= 1 }.reduce(0) { $0 + $1.spec.width }
        let shares = text.filter { $0.spec.width < 1 }.reduce(0) { $0 + $1.spec.width }
        let scale = min(1, budget / max(1, fixed + 100))
        let flexible = budget - fixed * scale
        var used = 0.0
        for (column, spec) in text {
            let width = spec.width >= 1 ? spec.width * scale : flexible * spec.width / shares
            let next = used + width
            column.width = next.rounded() - used.rounded()
            used = next
        }
    }
}
#endif
