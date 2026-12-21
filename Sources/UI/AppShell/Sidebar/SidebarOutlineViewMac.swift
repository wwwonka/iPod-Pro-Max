#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import MacTheme
import SwiftCrossUI

/// Own the visual target explicitly: source-list AppKit feedback does not reliably set
/// NSTableRowView.isTargetForDropOperation when custom rows draw a neutral selection.
final class MusicDropOutlineView: NSOutlineView {
    weak var coordinator: Sidebar.Coordinator?

    /// Where a section's rows start. A source list makes room for disclosure triangles only once
    /// some row can expand (Music's playlist folders) and keeps that room across reloads, so the
    /// same section sat 9 pt further left or right depending on what was shown first: every
    /// section now starts its rows here, triangles or not.
    static let firstRowX: CGFloat = SidebarOutlineStyle.firstRowX

    override func frameOfCell(atColumn column: Int, row: Int) -> NSRect {
        var frame = super.frameOfCell(atColumn: column, row: row)
        let level = self.level(forRow: row)
        guard level >= 1 else { return frame }
        let x = Self.firstRowX + indentationPerLevel * CGFloat(level - 1)
        frame.size.width = max(0, frame.maxX - x)
        frame.origin.x = x
        return frame
    }

    private var dropRow: Int?
    private var contextTargetID: String?
    private var contextTargetRow: Int?
    private var pendingEditWork: DispatchWorkItem?
    private lazy var insertionLine: DropInsertionLineView = {
        let view = DropInsertionLineView(frame: .zero)
        view.isHidden = true
        addSubview(view, positioned: .above, relativeTo: nil)
        return view
    }()

    /// The row whose context menu is open wears the accent ring, as in the Finder's sidebar.
    private var ringedRow: NeutralSidebarRow?

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = contextMenu(for: event)
        let row = row(at: convert(event.locationInWindow, from: nil))
        if menu != nil, row >= 0, let view = rowView(atRow: row, makeIfNecessary: false) as? NeutralSidebarRow {
            ringedRow = view
        }
        return menu
    }

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        ringedRow?.isContextTarget = true
    }

    override func didCloseMenu(_ menu: NSMenu, with event: NSEvent?) {
        super.didCloseMenu(menu, with: event)
        ringedRow?.isContextTarget = false
        ringedRow = nil
    }

    private func contextMenu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        let clickedRow = row(at: point)
        guard clickedRow >= 0, let node = item(atRow: clickedRow) as? Sidebar.Node else { return super.menu(for: event) }
        if let menu = editSidebarMenu(for: node) { return menu }
        guard case .playlist(let id) = node.item else { return super.menu(for: event) }
        contextTargetID = id
        contextTargetRow = clickedRow
        let menu = NSMenu()
        let sourceName = node.subscriptionID == nil ? nil : AppModel.shared.subscriptions.playlists[id]?.sourceName
        for action in SidebarRules.actions(subscribed: node.subscriptionID != nil, syncing: node.isSyncing, sourceName: sourceName,
                                           keepsUnofficialOut: AppModel.shared.subscriptions.keepsUnofficialOut(id)) {
            guard let action else { menu.addItem(.separator()); continue }
            let selector: Selector = switch action {
            case .stop: #selector(contextStopSubscription)
            case .refresh: #selector(contextRefreshSubscription)
            case .openSource: #selector(contextOpenSubscriptionURL)
            case .rename: #selector(contextRenamePlaylist)
            case .delete: #selector(contextDeletePlaylist)
            case .unsubscribe: #selector(contextUnsubscribePlaylist)
            case .keepUnofficialOut: #selector(contextToggleUnofficial)
            }
            let menuItem = NSMenuItem(title: action.title, action: selector, keyEquivalent: "")
            menuItem.target = self
            if case .keepUnofficialOut(let on) = action { menuItem.state = on ? .on : .off }
            menu.addItem(menuItem)
        }
        return menu
    }

    private func editSidebarMenu(for node: Sidebar.Node) -> NSMenu? {
        guard let entries = SidebarRules.musicSidebarMenuEntries(
            isMusicSection: coordinator?.media == .music,
            nodeTitle: node.title,
            itemPersistentName: node.item?.persistentName,
            hidden: coordinator?.hiddenEntries
        ) else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        let header = NSMenuItem(title: SidebarRules.showInSidebarTitle, action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        for item in entries {
            let entry = NSMenuItem(title: item.title, action: #selector(contextToggleEntry(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = item.persistentName
            entry.state = item.checked ? .on : .off
            entry.isEnabled = item.enabled
            menu.addItem(entry)
        }
        return menu
    }

    @objc private func contextToggleEntry(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        coordinator?.onToggleEntry(name)
    }

    @objc private func contextToggleUnofficial(_ sender: NSMenuItem) {
        guard let id = contextTargetID else { return }
        AppModel.shared.subscriptions.setKeepsUnofficialOut(sender.state != .on, of: id)
    }

    @objc private func contextRenamePlaylist() {
        guard let row = contextTargetRow else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  let cell = self.view(atColumn: 0, row: row, makeIfNecessary: true) as? Sidebar.SidebarCell else { return }
            cell.beginInlineEdit()
        }
    }

    @objc private func contextDeletePlaylist() {
        guard let id = contextTargetID else { return }
        coordinator?.onDeletePlaylist(id)
    }

    @objc private func contextRefreshSubscription() {
        guard let id = contextTargetID else { return }
        coordinator?.onRefreshSubscription(id)
    }

    @objc private func contextStopSubscription() {
        guard let id = contextTargetID else { return }
        coordinator?.onStopSubscription(id)
    }

    @objc private func contextOpenSubscriptionURL() {
        guard let id = contextTargetID,
              let sub = AppModel.shared.subscriptions.playlists[id],
              let url = URL(string: sub.sourceURL) else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func contextUnsubscribePlaylist() {
        guard let id = contextTargetID else { return }
        coordinator?.onUnsubscribePlaylist(id)
    }

    // MARK: Mouse & Keyboard

    override func mouseDown(with event: NSEvent) {
        pendingEditWork?.cancel()
        pendingEditWork = nil
        let startPoint = convert(event.locationInWindow, from: nil)
        let clickedRow = row(at: startPoint)
        if clickedRow >= 0,
           let responder = window?.firstResponder as? NSTextView,
           let clickedRowView = rowView(atRow: clickedRow, makeIfNecessary: false),
           responder.isDescendant(of: clickedRowView) {
            super.mouseDown(with: event)
            return
        }
        guard clickedRow >= 0,
              let node = item(atRow: clickedRow) as? Sidebar.Node,
              !node.isGroup,
              node.item != nil,
              let groupNode = parent(forItem: node) as? Sidebar.Node,
              let window else {
            super.mouseDown(with: event)
            return
        }

        let isPlaylist: Bool = { if case .playlist = node.item { return true }; return false }()
        let canDrag = SidebarRules.canDrag(siblingCount: groupNode.children.count,
                                         inFolder: groupNode.isFolder,
                                         isPlaylist: isPlaylist)
        let wasAlreadySelected = (clickedRow == selectedRow)
        if !canDrag {
            window.makeFirstResponder(self)
            selectIfNeeded(row: clickedRow, node: node, wasAlreadySelected: wasAlreadySelected)
            return
        }

        let prevSelectedRow = (!wasAlreadySelected && selectedRow >= 0)
            ? (rowView(atRow: selectedRow, makeIfNecessary: false) as? NeutralSidebarRow) : nil
        let pressedRow = !wasAlreadySelected
            ? (rowView(atRow: clickedRow, makeIfNecessary: false) as? NeutralSidebarRow) : nil

        var dragStarted = false
        var didForceClick = false
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp, .pressure]) {
            if next.type == .pressure {
                if !wasAlreadySelected && !didForceClick && next.stage >= 2 {
                    didForceClick = true
                    pressedRow?.isPressed = true
                    prevSelectedRow?.suppressSelection = true
                }
                continue
            }
            let currentPoint = convert(next.locationInWindow, from: nil)
            if next.type == .leftMouseUp {
                window.makeFirstResponder(self)
                if wasAlreadySelected, next.clickCount == 1, isPlaylist,
                   let cell = view(atColumn: 0, row: clickedRow, makeIfNecessary: false) as? Sidebar.SidebarCell,
                   let textField = cell.textField {
                    let textPt = cell.convert(currentPoint, from: self)
                    if textField.frame.insetBy(dx: -SidebarOutlineStyle.inlineEditHitOutsetX,
                                               dy: -SidebarOutlineStyle.inlineEditHitOutsetY).contains(textPt) {
                        pressedRow?.isPressed = false
                        prevSelectedRow?.suppressSelection = false
                        let work = DispatchWorkItem { [weak cell] in cell?.beginInlineEdit() }
                        pendingEditWork = work
                        DispatchQueue.main.asyncAfter(deadline: .now() + SidebarOutlineStyle.inlineEditDelay, execute: work)
                        return
                    }
                }
                selectIfNeeded(row: clickedRow, node: node, wasAlreadySelected: wasAlreadySelected)
                pressedRow?.isPressed = false
                prevSelectedRow?.suppressSelection = false
                return
            }
            if !didForceClick && hypot(currentPoint.x - startPoint.x, currentPoint.y - startPoint.y) >= SidebarOutlineStyle.dragThreshold {
                dragStarted = true
                break
            }
        }
        window.makeFirstResponder(self)
        pressedRow?.isPressed = false
        prevSelectedRow?.suppressSelection = false
        guard dragStarted else { return }

        SidebarRowDrag.run(
            in: self,
            window: window,
            node: node,
            groupNode: groupNode,
            initialRow: clickedRow,
            startPoint: startPoint,
            eventLocationInWindow: event.locationInWindow,
            wasAlreadySelected: wasAlreadySelected,
            insertionLine: insertionLine
        )
    }

    private func selectIfNeeded(row: Int, node: Sidebar.Node, wasAlreadySelected: Bool) {
        guard !wasAlreadySelected, let coordinator, coordinator.outlineView(self, shouldSelectItem: node) else { return }
        coordinator.suppressedSelectionItem = nil
        selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    }

    override func keyDown(with event: NSEvent) {
        if PageFocusMemory.keyCode(event, is: 123),
           let window {
            PageFocusMemory.focusRail(in: window)
            return
        }
        if PageFocusMemory.keyCode(event, is: 124) {
            PageFocusMemory.shared.restoreContent()
            return
        }
        if selectedRow >= 0, let node = item(atRow: selectedRow) as? Sidebar.Node,
           case .playlist(let id) = node.item,
           let action = SidebarRules.keyAction(keyCode: event.keyCode, isPlaylist: true, isSubscribed: node.subscriptionID != nil) {
            switch action {
            case .rename:
                if let cell = view(atColumn: 0, row: selectedRow, makeIfNecessary: false) as? Sidebar.SidebarCell {
                    cell.beginInlineEdit()
                    return
                }
            case .unsubscribe:
                coordinator?.onUnsubscribePlaylist(id)
                return
            }
        }
        if KeyboardNavigation.sidebarSwallows(keyCode: event.keyCode) { return }
        super.keyDown(with: event)
    }

    // MARK: External Track Drops

    // The table itself never handles the drag. Its own drop feedback (a rounded shape around the whole
    // row, wider than the row, which no setting turns off in the source-list style) only appears when
    // it validates a drop, so this view answers the drag events directly and draws the one highlight.
    func highlightDrop(row: Int?) {
        guard dropRow != row else { return }
        if let old = dropRow, old < numberOfRows {
            (rowView(atRow: old, makeIfNecessary: false) as? NeutralSidebarRow)?.isMusicDropTarget = false
        }
        dropRow = row
        if let row, row >= 0, row < numberOfRows {
            (rowView(atRow: row, makeIfNecessary: true) as? NeutralSidebarRow)?.isMusicDropTarget = true
        }
    }

    private func dropTarget(for sender: any NSDraggingInfo) -> (row: Int, target: SidebarRules.TrackDropTarget)? {
        let row = self.row(at: convert(sender.draggingLocation, from: nil))
        guard row >= 0, let node = item(atRow: row) as? Sidebar.Node,
              let payload = TrackDrag.payload, musicDragPayload(in: sender.draggingPasteboard) == payload,
              !TrackDrag.ids.isEmpty,
              let target = SidebarRules.trackDropTarget(for: node.item, isFolder: node.isFolder) else { return nil }
        return (row, target)
    }

    private func operation(for sender: any NSDraggingInfo) -> NSDragOperation {
        guard let hit = dropTarget(for: sender) else { highlightDrop(row: nil); return [] }
        highlightDrop(row: hit.row)
        return .copy
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { operation(for: sender) }
    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { operation(for: sender) }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) { highlightDrop(row: nil) }
    override func draggingEnded(_ sender: any NSDraggingInfo) { highlightDrop(row: nil) }
    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool { dropTarget(for: sender) != nil }
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        defer { highlightDrop(row: nil) }
        guard let hit = dropTarget(for: sender) else { return false }
        let pasteboardPayload = musicDragPayload(in: sender.draggingPasteboard)
        switch hit.target {
        case .device(let id):
            return TrackDrag.accept(pasteboardPayload, device: id)
        case .favorites:
            guard let pasteboardPayload, pasteboardPayload == TrackDrag.payload, !TrackDrag.ids.isEmpty else { return false }
            coordinator?.onAddTracksToFavorites(TrackDrag.ids)
            return true
        case .playlist(let id):
            guard let pasteboardPayload, pasteboardPayload == TrackDrag.payload, !TrackDrag.ids.isEmpty else { return false }
            coordinator?.onAddTracksToPlaylist(TrackDrag.ids, id)
            return true
        }
    }
    override func concludeDragOperation(_ sender: (any NSDraggingInfo)?) { highlightDrop(row: nil) }
}
#endif
