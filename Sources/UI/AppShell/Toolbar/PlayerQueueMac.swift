#if canImport(AppKitBackend)
import AppKit
import AppLogic
import MacTheme
import SwiftCrossUI

@MainActor final class PlayerQueuePopover: NSObject, NSPopoverDelegate {
    static let shared = PlayerQueuePopover()
    private let popover = NSPopover()
    private weak var button: NSButton?
    override init() {
        super.init(); popover.behavior = .transient; popover.delegate = self
        popover.contentViewController = PlayerQueueViewController(playback: AppModel.shared.playback)
        popover.contentSize = PlayerQueueStyle.size
    }
    func toggle(from button: NSButton) {
        if popover.isShown { popover.performClose(nil); return }
        self.button = button
        (button as? ToolbarPlaybackButton)?.isLatched = true
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }
    func popoverDidClose(_ notification: Notification) { (button as? ToolbarPlaybackButton)?.isLatched = false }
}

@MainActor final class PlayerQueueViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private let playback: PlaybackController
    init(playback: PlaybackController) { self.playback = playback; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError() }
    private let table = QueueTable()
    private let empty = NSTextField(labelWithString: PlayerQueueRules.emptyText)
    private let shuffle = NSButton(), repeatButton = NSButton(), clear = NSButton(title: PlayerQueueRules.clearText, target: nil, action: nil)
    private var subscription: ChangeObservation?
    private var revision = -1
    private var renderedShuffle: Bool?
    private var renderedRepeat: Int?
    private var rows: [TrackRow] = []
    private var draggedIDs: [String] = []
    private var dragCancelled = false
    private var escapeMonitor: Any?
    private static let queueType = NSPasteboard.PasteboardType("com.ippm.queue.ids")

    override func loadView() {
        let glass = NSVisualEffectView(frame: NSRect(origin: .zero, size: PlayerQueueStyle.size))
        glass.material = .popover; glass.blendingMode = .withinWindow; glass.state = .active
        view = glass
        for (button, symbol, label, action, x) in [
            (shuffle, "shuffle", PlayerQueueRules.shuffleText, #selector(shuffleQueue), PlayerQueueStyle.shuffleX),
            (repeatButton, "repeat", PlayerQueueRules.repeatText, #selector(repeatQueue), PlayerQueueStyle.repeatX)] {
            button.title = ""; button.image = systemSymbol(symbol, pointSize: PlayerQueueStyle.controlSize); button.isBordered = false
            button.frame = PlayerQueueStyle.controlFrame(x: x); button.target = self; button.action = action
            button.setAccessibilityLabel(label); view.addSubview(button)
        }
        clear.bezelStyle = .rounded; clear.controlSize = .small; clear.font = .systemFont(ofSize: PlayerQueueStyle.titleSize)
        clear.imagePosition = .noImage; clear.title = PlayerQueueRules.clearText
        clear.frame = PlayerQueueStyle.clearFrame; clear.target = self; clear.action = #selector(clearQueue); view.addSubview(clear)
        let column = NSTableColumn(identifier: .init("track")); column.width = PlayerQueueStyle.size.width; table.addTableColumn(column); table.headerView = nil
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.frame = NSRect(x: 0, y: 0, width: PlayerQueueStyle.size.width, height: 0)
        table.dataSource = self; table.delegate = self; table.rowHeight = PlayerQueueStyle.rowHeight
        table.backgroundColor = .clear; table.usesAlternatingRowBackgroundColors = false
        table.allowsMultipleSelection = true; table.target = self; table.doubleAction = #selector(playSelected)
        table.deleteSelection = { [weak self] in self?.removeSelected() }
        table.registerForDraggedTypes([Self.queueType, .string])
        table.setDraggingSourceOperationMask([.move, .delete], forLocal: true)
        table.setDraggingSourceOperationMask(.delete, forLocal: false)
        let scroll = NSScrollView(frame: PlayerQueueStyle.scrollFrame)
        scroll.drawsBackground = false; scroll.contentView.drawsBackground = false
        scroll.autoresizingMask = [.width, .height]; scroll.documentView = table; scroll.hasVerticalScroller = true
        view.addSubview(scroll)
        empty.alignment = .center; empty.textColor = .secondaryLabelColor
        empty.frame = PlayerQueueStyle.emptyFrame; view.addSubview(empty)
        subscription = playback.didChange.observe { [weak self] in self?.refresh() }
        refresh()
    }

    #if APP_CHECKS
    func checkPresentation(expectedCount: Int) {
        _ = view; view.layoutSubtreeIfNeeded()
        precondition(table.numberOfRows == expectedCount, "Queue must show the frozen order")
        precondition(table.visibleRect.height <= PlayerQueueStyle.size.height, "The queue must remain a virtualized viewport")
        if rows.count >= 5 { checkGroupDrag() }
        playback.clearUpcoming(); refresh()
        precondition(table.numberOfRows == 1, "Clear must keep the playing row")
    }

    private func checkGroupDrag() {
        let current = rows[0].id, moving = [rows[1].id, rows[3].id]
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.writeObjects(moving.map { id -> NSPasteboardItem in
            let item = NSPasteboardItem(); item.setString(id, forType: Self.queueType); return item
        })
        precondition(acceptPasteboard(board, at: rows.count))
        precondition(playback.queueRows.suffix(2).map(\.id) == moving && playback.queueRows.first?.id == current)
        draggedIDs = moving; dragCancelled = true
        finishDrag(at: NSPoint(x: -1000, y: -1000), operation: [])
        precondition(playback.queueRows.suffix(2).map(\.id) == moving, "Escape outside the queue preserves all dragged tracks")
        draggedIDs = moving; dragCancelled = false
        finishDrag(at: NSPoint(x: -1000, y: -1000), operation: .delete)
        precondition(!playback.queueRows.contains { moving.contains($0.id) })
        log("PASS: native multi-item queue drop preserves group order; cancelled outside drag retains tracks; deletion removes the group")
    }
    #endif

    func snapshot(to path: String) {
        _ = view
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        view.layoutSubtreeIfNeeded(); window.displayIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    override func viewWillAppear() { super.viewWillAppear(); refresh() }

    private func refresh() {
        if renderedShuffle != playback.shuffled {
            renderedShuffle = playback.shuffled
            shuffle.contentTintColor = playback.shuffled ? .controlAccentColor : nil
        }
        if renderedRepeat != playback.repeatMode.rawValue {
            renderedRepeat = playback.repeatMode.rawValue
            repeatButton.contentTintColor = playback.repeatMode == .off ? nil : .controlAccentColor
            repeatButton.image = systemSymbol(PlayerQueueRules.repeatSymbol(for: playback.repeatMode), pointSize: PlayerQueueStyle.controlSize)
        }
        clear.isEnabled = playback.queueRows.count > 1
        guard revision != playback.queueRevision else { return }
        revision = playback.queueRevision; rows = playback.queueRows
        empty.isHidden = rows.count > 1
        // The current row remains available above the empty-state caption.
        table.reloadData()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard rows.indices.contains(row) else { return nil }
        let cell = table.makeView(withIdentifier: .init("queue-row"), owner: self) as? QueueCell ?? QueueCell()
        cell.identifier = .init("queue-row")
        cell.configure(rows[row], current: row == 0, cover: playback.cover(of: rows[row]))
        return cell
    }

    @objc private func shuffleQueue() { playback.toggleShuffle() }
    @objc private func repeatQueue() { playback.cycleRepeat() }
    @objc private func clearQueue() { playback.clearUpcoming() }
    @objc private func playSelected() {
        let row = table.clickedRow >= 0 ? table.clickedRow : table.selectedRow
        if rows.indices.contains(row) { playback.jump(to: rows[row].id) }
    }
    private func removeSelected() {
        playback.removeFromQueue(Set(PlayerQueueRules.movableIDs(table.selectedRowIndexes, in: rows)))
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard row > 0, rows.indices.contains(row) else { return nil }
        let item = NSPasteboardItem(); item.setString(rows[row].id, forType: Self.queueType); return item
    }

    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forRowIndexes rowIndexes: IndexSet) {
        dragCancelled = false
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { self?.dragCancelled = true }
            return event
        }
        draggedIDs = PlayerQueueRules.movableIDs(rowIndexes, in: rows)
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
        tableView.setDropRow(max(1, row), dropOperation: .above)
        if !queueIDs(from: info.draggingPasteboard).isEmpty { return .move }
        return info.draggingPasteboard.string(forType: .string) == TrackDrag.payload && !TrackDrag.ids.isEmpty ? .copy : []
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        acceptPasteboard(info.draggingPasteboard, at: max(0, row - 1))
    }

    private func acceptPasteboard(_ pasteboard: NSPasteboard, at offset: Int) -> Bool {
        let ids = queueIDs(from: pasteboard)
        if !ids.isEmpty { playback.moveInQueue(ids, to: offset); return true }
        guard pasteboard.string(forType: .string) == TrackDrag.payload else { return false }
        return playback.enqueue(ids: TrackDrag.ids, at: offset)
    }

    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        finishDrag(at: screenPoint, operation: operation)
    }

    private func finishDrag(at screenPoint: NSPoint, operation: NSDragOperation) {
        defer {
            draggedIDs = []
            if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
            escapeMonitor = nil
        }
        // A cancelled drag is never a deletion, even with the pointer outside.
        if PlayerQueueRules.removesAfterDrag(cancelled: dragCancelled, hasTracks: !draggedIDs.isEmpty,
                                             deleting: operation == .delete,
                                             droppedOutside: operation.isEmpty && view.window?.frame.contains(screenPoint) == false) {
            playback.removeFromQueue(Set(draggedIDs))
        }
    }

    private func queueIDs(from pasteboard: NSPasteboard) -> [String] {
        pasteboard.pasteboardItems?.compactMap { $0.string(forType: Self.queueType) } ?? []
    }
    deinit { if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) } }
}

@MainActor private final class QueueTable: NSTableView {
    var deleteSelection: () -> Void = {}
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 51 || event.keyCode == 117 { deleteSelection() } else { super.keyDown(with: event) }
    }
}

@MainActor private final class QueueCell: NSTableCellView {
    private let art = SongLead(.cover(radius: PlayerQueueStyle.coverRadius), artworkOnly: true)
    private let title = NSTextField(labelWithString: "")
    private let artist = NSTextField(labelWithString: "")
    private let duration = NSTextField(labelWithString: "")

    override init(frame: NSRect) {
        super.init(frame: frame)
        title.font = .systemFont(ofSize: PlayerQueueStyle.titleSize, weight: .medium)
        artist.font = .systemFont(ofSize: PlayerQueueStyle.detailSize); artist.textColor = .secondaryLabelColor
        duration.font = .monospacedDigitSystemFont(ofSize: PlayerQueueStyle.detailSize, weight: .regular); duration.textColor = .secondaryLabelColor
        for field in [title, artist] { field.lineBreakMode = .byTruncatingTail }
        for child in [art, title, artist, duration] { addSubview(child) }
    }
    required init?(coder: NSCoder) { fatalError() }

    func configure(_ track: TrackRow, current: Bool, cover: URL?) {
        title.stringValue = PlayerQueueRules.title(track, current: current)
        artist.stringValue = track.artist; duration.stringValue = track.duration
        art.showCover(cover, songID: track.id, pixels: PlayerQueueStyle.coverPixels)
    }

    override func layout() {
        super.layout()
        art.frame = PlayerQueueStyle.coverFrame
        title.frame = PlayerQueueStyle.titleFrame(width: bounds.width)
        artist.frame = PlayerQueueStyle.artistFrame(width: bounds.width)
        duration.frame = PlayerQueueStyle.durationFrame(width: bounds.width)
    }
}
#endif
