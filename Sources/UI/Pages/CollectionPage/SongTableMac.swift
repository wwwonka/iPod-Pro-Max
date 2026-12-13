#if canImport(AppKitBackend)
import AppKit
import AppLogic
import iPodKit
import MediaKit
import SwiftCrossUI

/// Column starts inside a playlist song's card; the heading row and the cells share them.
struct PlaylistColumns {
    let thumb: CGFloat, song: CGFloat, artist: CGFloat, album: CGFloat, timeRight: CGFloat
    init(card: NSRect) {
        thumb = card.minX + PageMetrics.thumbX
        song = thumb + PageMetrics.thumbSize + 12
        timeRight = card.maxX - PageMetrics.timeTrailing
        // Song, Artist and Album share what the time leaves, as Apple Music weighs them.
        let span = max(0, timeRight - 64 - song)
        artist = (song + span * 0.44).rounded()
        album = (song + span * 0.72).rounded()
    }
}

/// "Song  Artist  Album  Time" above a playlist's songs, aligned on the cells' columns.
@MainActor final class PlaylistColumnHeader: NSView {
    private let labels = ["Song", "Artist", "Album", "Time"].map { title -> NSTextField in
        let field = NSTextField(labelWithString: title)
        field.font = .systemFont(ofSize: PageMetrics.headerFontSize, weight: .medium)
        field.textColor = .secondaryLabelColor
        return field
    }
    private let rule = NSBox()
    override init(frame: NSRect) {
        super.init(frame: frame)
        labels[3].alignment = .right
        rule.boxType = .custom; rule.borderWidth = 0
        rule.fillColor = NSColor.labelColor.withAlphaComponent(0.08)
        labels.forEach(addSubview); addSubview(rule)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func layout() {
        super.layout()
        let card = NSRect(x: PageMetrics.margin, y: 0, width: max(0, bounds.width - PageMetrics.margin - PageMetrics.rightMargin), height: bounds.height)
        let c = PlaylistColumns(card: card)
        let h = ceil(labels[0].intrinsicContentSize.height)
        let y = (bounds.height - h) / 2 - 2
        labels[0].frame = NSRect(x: c.thumb, y: y, width: c.artist - c.thumb - 12, height: h)
        labels[1].frame = NSRect(x: c.artist, y: y, width: c.album - c.artist - 12, height: h)
        labels[2].frame = NSRect(x: c.album, y: y, width: c.timeRight - 64 - c.album, height: h)
        labels[3].frame = NSRect(x: c.timeRight - 60, y: y, width: 60, height: h)
        rule.frame = NSRect(x: card.minX, y: bounds.height - 0.5, width: card.width, height: 0.5)
    }
}

// MARK: - Songs

/// A song's row: its card (every other row), the hover highlight and the selection, drawn inside
/// the card's bounds; the margin on the left holds the favorite.
@MainActor final class SongRowView: NSTableRowView {
    var hovered = false { didSet { if hovered != oldValue { cell?.hovered = hovered } } }
    var cell: SongCell? { numberOfColumns > 0 ? view(atColumn: 0) as? SongCell : nil }
    override var isSelected: Bool { didSet { cell?.selected = isSelected } }
    override var isEmphasized: Bool {
        didSet {
            cell?.entranceContent.emphasized = isEmphasized
            cell?.refreshEmphasis()
        }
    }
    override func drawBackground(in dirtyRect: NSRect) {}
    override func drawSelection(in dirtyRect: NSRect) {}
}

/// The page's song list: hover, double-click to play, drag, ⌘I and the context menu.
@MainActor final class SongTable: MusicTrackTable, NSTableViewDataSource, NSTableViewDelegate {
    var rows: [TrackRow] = []
    var folder: URL?
    var playlistMode = false
    var onPlay: (TrackRow, [TrackRow]) -> Void = { _, _ in }
    var onToggleFavorite: (([String], Bool) -> Void)?
    var onRowAdded: (NSTableRowView, Int) -> Void = { _, _ in }
    var onCancel: () -> Void = {}
    private var songHoverRow = -1
    private var area: NSTrackingArea?
    private var dragPayload: String?
    private var menuSongs: [TrackRow]?
    private var playbackToken: SwiftCrossUI.Cancellable?
    private var spectrumToken: SwiftCrossUI.Cancellable?
    private var spectrumLink: LCDSpectrumDisplayLink?
    private var visibilityObserver: NSObjectProtocol?

    init() {
        super.init(frame: .zero)
        let column = NSTableColumn(identifier: .init("song"))
        addTableColumn(column)
        headerView = nil
        rowHeight = PageMetrics.rowHeight
        intercellSpacing = .zero
        backgroundColor = .clear
        allowsMultipleSelection = true
        columnAutoresizingStyle = .noColumnAutoresizing
        selectionHighlightStyle = .regular
        focusRingType = .none
        if #available(macOS 11, *) { style = .plain }
        dataSource = self; delegate = self
        target = self; doubleAction = #selector(playClicked)
        setDraggingSourceOperationMask(.copy, forLocal: true)
        setDraggingSourceOperationMask(.copy, forLocal: false)
        wantsLayer = true
        playbackToken = PlaybackController.shared.didChange.observe { [weak self] in self?.refreshPlayback() }
        spectrumToken = PlayerDisplayController.shared.didChange.observe { [weak self] in self?.refreshSpectrumLink() }
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit {
        spectrumLink?.stop()
        if let visibilityObserver { NotificationCenter.default.removeObserver(visibilityObserver) }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let visibilityObserver { NotificationCenter.default.removeObserver(visibilityObserver) }
        visibilityObserver = window.map { window in
            NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshSpectrumLink() }
            }
        }
        refreshPlayback()
    }
    func refreshPlayback() {
        let playback = PlaybackController.shared
        enumerateAvailableRowViews { view, row in
            guard self.rows.indices.contains(row), let cell = view.view(atColumn: 0) as? SongCell else { return }
            cell.isCurrent = self.rows[row].id == playback.track?.id
            cell.isPlaying = playback.playing && cell.isCurrent
        }
        refreshSpectrumLink()
    }
    func refreshSpectrumLink() {
        let player = PlaybackController.shared
        let index = player.track.flatMap { track in rows.firstIndex { $0.id == track.id } }
        let cell = index.flatMap { view(atColumn: 0, row: $0, makeIfNecessary: false) as? SongCell }
        let visible = window?.occlusionState.contains(.visible) == true && !isHiddenOrHasHiddenAncestor
            && cell.map { !$0.bars.isHidden && $0.convert($0.bounds, to: self).intersects(visibleRect) } == true
        guard visible, player.playing else { spectrumLink?.stop(); return }
        if spectrumLink == nil { spectrumLink = LCDSpectrumDisplayLink { [weak self] in self?.updateAudioBars() } }
        spectrumLink?.start(reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        updateAudioBars()
    }
    private func updateAudioBars() {
        guard PlaybackController.shared.playing, let id = PlaybackController.shared.track?.id,
              let index = rows.firstIndex(where: { $0.id == id }),
              let cell = view(atColumn: 0, row: index, makeIfNecessary: false) as? SongCell else { spectrumLink?.stop(); return }
        cell.bars.levels = songAudioBarLevels(at: PlaybackController.shared.exactPosition)
    }

    func show(_ rows: [TrackRow]) {
        guard !self.rows.sameStorage(as: rows) && self.rows != rows else { return }
        let selection = selectedRowIndexes
        self.rows = rows; reloadData()
        selectRowIndexes(IndexSet(selection.filter { rows.indices.contains($0) }), byExtendingSelection: false)
    }
    func refreshFavorites() {
        enumerateAvailableRowViews { view, row in
            guard self.rows.indices.contains(row) else { return }
            (view.view(atColumn: 0) as? SongCell)?.isFavorite = ListAppearance.shared.isFavorite(self.rows[row])
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        SongRowView()
    }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("songCell")
        let cell = makeView(withIdentifier: id, owner: nil) as? SongCell ?? { let c = SongCell(frame: .zero); c.identifier = id; return c }()
        let song = rows[row]
        cell.entranceContent.layer?.removeAnimation(forKey: "enter")
        cell.entranceContent.text.layer?.removeAnimation(forKey: "enterText")
        cell.entranceContent.alphaValue = 1
        cell.entranceContent.text.alphaValue = 1
        cell.playlistMode = playlistMode
        cell.show(song, favorite: ListAppearance.shared.isFavorite(song), folder: folder)
        if let key = song.subscriptionKey, let state = coordinator?.subscriptionStates[key], song.path == nil {
            let status = subscriptionStatusPresentation(for: state)
            cell.time.stringValue = status.text
            cell.toolTip = status.tooltip
        } else { cell.toolTip = nil }
        cell.entranceContent.isCard = row % 2 == 0
        cell.hovered = row == songHoverRow
        cell.isCurrent = song.id == PlaybackController.shared.track?.id
        cell.isPlaying = cell.isCurrent && PlaybackController.shared.playing
        cell.entranceContent.joinsAbove = (row > 0 && selectedRowIndexes.contains(row - 1))
        cell.entranceContent.joinsBelow = selectedRowIndexes.contains(row + 1)
            cell.onFavorite = { [weak self, weak cell] in
                guard let self, let cell else { return }
                let index = self.row(for: cell)
                guard self.rows.indices.contains(index) else { return }
                let now = !ListAppearance.shared.isFavorite(self.rows[index])
                cell.isFavorite = now
                self.onToggleFavorite?([self.rows[index].id], now)
            }
            cell.onMore = { [weak self, weak cell] anchor in
            guard let self, let cell else { return }
            let index = self.row(for: cell)
            guard index >= 0 else { return }
            if self.coordinator != nil, !self.selectedRowIndexes.contains(index) {
                self.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            }
            let songs = self.selectedRowIndexes.contains(index) ? self.selectedSongs() : [self.rows[index]]
            self.songMenu(songs: songs).popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.bounds.maxY + 4), in: anchor)
        }
        return cell
    }
    func tableView(_ tableView: NSTableView, didAdd rowView: NSTableRowView, forRow row: Int) {
        if let rowView = rowView as? SongRowView {
            rowView.hovered = row == songHoverRow
            rowView.cell?.selected = rowView.isSelected
            rowView.cell?.entranceContent.emphasized = rowView.isEmphasized
            rowView.cell?.refreshEmphasis()
        }
        onRowAdded(rowView, row)
        refreshSpectrumLink()
    }

    // Hover
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let next = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(next); area = next
    }
    override func mouseMoved(with event: NSEvent) { setHovered(row(at: convert(event.locationInWindow, from: nil))) }
    override func mouseExited(with event: NSEvent) { setHovered(-1) }
    func refreshHover() {
        guard let window else { return }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        setHovered(visibleRect.contains(point) ? row(at: point) : -1)
        refreshSpectrumLink()
    }
    private func setHovered(_ row: Int) {
        guard row != songHoverRow else { return }
        if songHoverRow >= 0, songHoverRow < numberOfRows { (rowView(atRow: songHoverRow, makeIfNecessary: false) as? SongRowView)?.hovered = false }
        songHoverRow = row
        if row >= 0, row < numberOfRows { (rowView(atRow: row, makeIfNecessary: false) as? SongRowView)?.hovered = true }
        refreshSpectrumLink()
    }

    // A click on ♥/★ toggles favorite, ··· opens menu, ▶ plays at once; a double-click anywhere plays.
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let clicked = row(at: point)
        if clicked >= 0, let cell = view(atColumn: 0, row: clicked, makeIfNecessary: false) as? SongCell {
            if !cell.favorite.isHidden, cell.favorite.bounds.insetBy(dx: -4, dy: -4).contains(cell.favorite.convert(point, from: self)) {
                cell.favorite.performClick(nil); return
            }
            if cell.more.bounds.contains(cell.more.convert(point, from: self)) {
                cell.more.performClick(nil); return
            }
            if event.clickCount == 1, !cell.play.isHidden, cell.play.frame.insetBy(dx: -8, dy: -8).contains(cell.convert(point, from: self)) {
                play(clicked)
                return
            }
        }
        super.mouseDown(with: event)
    }
    @objc private func playClicked() { play(clickedRow) }
    private func play(_ index: Int) {
        guard rows.indices.contains(index), rows[index].path != nil else { return }
        if PlaybackController.shared.track?.id == rows[index].id { PlaybackController.shared.toggle(); return }
        PlayerArtwork.folder = folder
        onPlay(rows[index], rows)
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        coordinator?.tableViewSelectionDidChange(notification)
        enumerateAvailableRowViews { view, row in
            guard let cell = view.view(atColumn: 0) as? SongCell else { return }
            cell.selected = self.selectedRowIndexes.contains(row)
            cell.entranceContent.joinsAbove = (row > 0 && self.selectedRowIndexes.contains(row - 1))
            cell.entranceContent.joinsBelow = self.selectedRowIndexes.contains(row + 1)
        }
    }

    func handleEscape() {
        if !selectedRowIndexes.isEmpty { deselectAll(nil) }
        else { onCancel() }
    }
    override func cancelOperation(_ sender: Any?) { handleEscape() }
    // Selection, ⌘I and menus
    func selectedSongs() -> [TrackRow] {
        TrackInfoSelection.songs([selectedRowIndexes.compactMap { rows.indices.contains($0) ? rows[$0] : nil }])
    }
    override func becomeFirstResponder() -> Bool {
        TrackInfoCommand.register({ [weak self] in self?.selectedSongs() ?? [] },
                                  listing: { [weak self] in self.map { TrackInfoSelection.songs([$0.rows]) } ?? [] })
        return super.becomeFirstResponder()
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { handleEscape(); return }
        if TrackInfoCommand.handle(event, selectedSongs) { return }
        if event.keyCode == 36 || event.keyCode == 76, let first = selectedRowIndexes.first { play(first); return }  // Return
        super.keyDown(with: event)
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        if coordinator != nil { return super.menu(for: event) }
        let clicked = row(at: convert(event.locationInWindow, from: nil))
        guard clicked >= 0 else { return nil }
        if !selectedRowIndexes.contains(clicked) { selectRowIndexes(IndexSet(integer: clicked), byExtendingSelection: false) }
        return songMenu()
    }
    func songMenu(songs: [TrackRow]? = nil) -> NSMenu {
        let targets = songs ?? selectedSongs()
        if coordinator != nil, !rows.isEmpty {
            if songs?.count == rows.count { selectAll(nil) }
            return menuForRow(selectedRowIndexes.first ?? 0) ?? NSMenu()
        }
        menuSongs = targets
        let menu = NSMenu()
        for (title, action) in [("Play Next", #selector(albumPagePlayNext)), ("Add to Queue", #selector(albumPageAddToQueue))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: ""); item.target = self; menu.addItem(item)
        }
        let info = TrackInfoCommand.menuItem(for: targets)
        let batch = BatchLookupCommand.menuItem(for: targets)
        if info != nil || batch != nil {
            menu.addItem(.separator())
            if let batch { menu.addItem(batch) }
            if let info { menu.addItem(info) }
        }
        return menu
    }
    @objc private func albumPagePlayNext() { enqueue(next: true) }
    @objc private func albumPageAddToQueue() { enqueue(next: false) }
    private func enqueue(next: Bool) {
        PlayerArtwork.folder = folder
        PlaybackController.shared.enqueue(menuSongs ?? selectedSongs(), next: next)
    }

    // Drag
    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        if let coordinator { return coordinator.tableView(tableView, pasteboardWriterForRow: row) }
        guard rows.indices.contains(row) else { return nil }
        if dragPayload == nil {
            let indexes = selectedRowIndexes.contains(row) ? selectedRowIndexes : IndexSet(integer: row)
            dragPayload = TrackDrag.begin(indexes.compactMap { rows.indices.contains($0) ? rows[$0].id : nil })
        }
        guard let dragPayload else { return nil }
        let item = NSPasteboardItem()
        item.setString(dragPayload, forType: .string)
        return item
    }
    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        coordinator?.tableView(tableView, draggingSession: session, endedAt: screenPoint, operation: operation)
        dragPayload = nil
        TrackDrag.end()
    }
    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
        coordinator?.tableView(tableView, validateDrop: info, proposedRow: row, proposedDropOperation: operation) ?? []
    }
    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation operation: NSTableView.DropOperation) -> Bool {
        coordinator?.tableView(tableView, acceptDrop: info, row: row, dropOperation: operation) ?? false
    }
}
#endif
