#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import iPodKit
import MediaKit
import SwiftCrossUI

private final class DropInsertionLineView: NSView {
    var circleX: CGFloat = 10 { didSet { if oldValue != circleX { needsDisplay = true } } }
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        let accent = NSColor.controlAccentColor
        let circleDiameter: CGFloat = 7
        let midY = bounds.midY
        let circleRect = NSRect(x: circleX, y: midY - circleDiameter / 2, width: circleDiameter, height: circleDiameter)
        let linePath = NSBezierPath()
        linePath.lineWidth = 2
        linePath.move(to: NSPoint(x: circleRect.maxX, y: midY))
        linePath.line(to: NSPoint(x: bounds.maxX - 8, y: midY))
        accent.setStroke()
        linePath.stroke()

        let circlePath = NSBezierPath(ovalIn: circleRect)
        circlePath.lineWidth = 1.8
        NSColor.windowBackgroundColor.setFill()
        circlePath.fill()
        accent.setStroke()
        circlePath.stroke()
    }
}

/// Own the visual target explicitly: source-list AppKit feedback does not reliably set
/// NSTableRowView.isTargetForDropOperation when custom rows draw a neutral selection.
final class MusicDropOutlineView: NSOutlineView {
    weak var coordinator: Sidebar.Coordinator?

    /// Where a section's rows start. A source list makes room for disclosure triangles only once
    /// some row can expand (Music's playlist folders) and keeps that room across reloads, so the
    /// same section sat 9 pt further left or right depending on what was shown first: every
    /// section now starts its rows here, triangles or not.
    static let firstRowX: CGFloat = 25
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
        guard case .playlist(let id) = node.item else {
            return super.menu(for: event)
        }
        contextTargetID = id
        contextTargetRow = clickedRow
        let menu = NSMenu()
        let sourceName = node.subscriptionID == nil ? nil : SubscriptionController.shared.subscription(forPlaylistID: id)?.sourceName
        for action in SidebarRules.actions(subscribed: node.subscriptionID != nil, syncing: node.isSyncing, sourceName: sourceName) {
            guard let action else { menu.addItem(.separator()); continue }
            let selector: Selector
            switch action {
            case .stop: selector = #selector(contextStopSubscription)
            case .refresh: selector = #selector(contextRefreshSubscription)
            case .openSource: selector = #selector(contextOpenSubscriptionURL)
            case .rename: selector = #selector(contextRenamePlaylist)
            case .delete: selector = #selector(contextDeletePlaylist)
            case .unsubscribe: selector = #selector(contextUnsubscribePlaylist)
            }
            let menuItem = NSMenuItem(title: action.title, action: selector, keyEquivalent: "")
            menuItem.target = self
            menu.addItem(menuItem)
        }
        return menu
    }

    /// Edit Sidebar, on the Music header or one of its Library rows: a check per entry.
    private func editSidebarMenu(for node: Sidebar.Node) -> NSMenu? {
        guard let coordinator, coordinator.media == .music else { return nil }
        let isLibraryRow = node.item?.persistentName.map(SidebarEntries.music.contains) ?? false
        let isMusicHeader = node.item == nil && node.title == "Music"
        guard isLibraryRow || isMusicHeader else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        let header = NSMenuItem(title: "Show in Sidebar", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        let visibleCount = SidebarEntries.visible(hidden: coordinator.hiddenEntries).count
        for name in SidebarEntries.music {
            guard let item = SidebarItem(persistentName: name) else { continue }
            let shown = SidebarEntries.isVisible(name, hidden: coordinator.hiddenEntries)
            let entry = NSMenuItem(title: item.title, action: #selector(contextToggleEntry(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = name
            entry.state = shown ? .on : .off
            entry.isEnabled = !(shown && visibleCount == 1)
            menu.addItem(entry)
        }
        return menu
    }

    @objc private func contextToggleEntry(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        coordinator?.onToggleEntry(name)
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
              let sub = SubscriptionController.shared.subscription(forPlaylistID: id),
              let url = URL(string: sub.sourceURL) else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func contextUnsubscribePlaylist() {
        guard let id = contextTargetID else { return }
        coordinator?.onUnsubscribePlaylist(id)
    }

    override func mouseDown(with event: NSEvent) {
        pendingEditWork?.cancel()
        pendingEditWork = nil
        let startPoint = convert(event.locationInWindow, from: nil)
        var clickedRow = row(at: startPoint)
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

        let canDrag = SidebarRules.canDrag(siblingCount: groupNode.children.count, inFolder: groupNode.isFolder, isPlaylist: {
            if case .playlist = node.item { return true }
            return false
        }())
        let wasAlreadySelected = (clickedRow == selectedRow)
        if !canDrag {
            window.makeFirstResponder(self)
            if !wasAlreadySelected, let coordinator, coordinator.outlineView(self, shouldSelectItem: node) {
                coordinator.suppressedSelectionItem = nil
                selectRowIndexes(IndexSet(integer: clickedRow), byExtendingSelection: false)
            }
            return
        }

        let prevSelectedRow = (!wasAlreadySelected && selectedRow >= 0) ? (rowView(atRow: selectedRow, makeIfNecessary: false) as? NeutralSidebarRow) : nil
        let pressedRow = !wasAlreadySelected ? (rowView(atRow: clickedRow, makeIfNecessary: false) as? NeutralSidebarRow) : nil

        // Wait for either a click release, force-click pressure, or a drag past the movement threshold.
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
                if wasAlreadySelected,
                   next.clickCount == 1,
                   case .playlist = node.item,
                   let cell = view(atColumn: 0, row: clickedRow, makeIfNecessary: false) as? Sidebar.SidebarCell,
                   let textField = cell.textField {
                    let textPt = cell.convert(currentPoint, from: self)
                    if textField.frame.insetBy(dx: -2, dy: -4).contains(textPt) {
                        pressedRow?.isPressed = false
                        prevSelectedRow?.suppressSelection = false
                        let work = DispatchWorkItem { [weak cell] in
                            cell?.beginInlineEdit()
                        }
                        pendingEditWork = work
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
                        return
                    }
                }
                if !wasAlreadySelected, let coordinator, coordinator.outlineView(self, shouldSelectItem: node) {
                    coordinator.suppressedSelectionItem = nil
                    selectRowIndexes(IndexSet(integer: clickedRow), byExtendingSelection: false)
                }
                pressedRow?.isPressed = false
                prevSelectedRow?.suppressSelection = false
                return
            }
            if !didForceClick && hypot(currentPoint.x - startPoint.x, currentPoint.y - startPoint.y) >= 4 {
                dragStarted = true
                break
            }
        }
        window.makeFirstResponder(self)
        pressedRow?.isPressed = false
        prevSelectedRow?.suppressSelection = false
        guard dragStarted, canDrag else { return }

        if wasAlreadySelected, let item = node.item {
            coordinator?.suppressedSelectionItem = item
            coordinator?.isSyncingSelection = true
            deselectAll(nil)
            coordinator?.isSyncingSelection = false
        }

        let wasExpandedFolder = node.isFolder && isItemExpanded(node)
        if wasExpandedFolder {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                context.allowsImplicitAnimation = true
                self.animator().collapseItem(node)
            }
            let refreshed = row(forItem: node)
            if refreshed >= 0 { clickedRow = refreshed }
        }

        let siblingRows = groupNode.children.compactMap { child -> Int? in
            let r = row(forItem: child)
            return r >= 0 ? r : nil
        }
        guard siblingRows.count == groupNode.children.count,
              let startIndex = siblingRows.firstIndex(of: clickedRow) else { return }

        let slotRects = siblingRows.map { rect(ofRow: $0) }
        let rowViews = siblingRows.map { rowView(atRow: $0, makeIfNecessary: true) }
        let blockRowViews: [[NSTableRowView]] = groupNode.children.map { child in
            var rows: [Int] = []
            let r = row(forItem: child)
            if r >= 0 { rows.append(r) }
            if child.isFolder && isItemExpanded(child) {
                for sub in child.children {
                    let sr = row(forItem: sub)
                    if sr >= 0 { rows.append(sr) }
                }
            }
            return rows.compactMap { rowView(atRow: $0, makeIfNecessary: true) }
        }
        let blockHeights: [CGFloat] = groupNode.children.map { child in
            var h: CGFloat = 0
            let r = row(forItem: child)
            if r >= 0 { h += rect(ofRow: r).height }
            if child.isFolder && isItemExpanded(child) {
                for sub in child.children {
                    let sr = row(forItem: sub)
                    if sr >= 0 { h += rect(ofRow: sr).height }
                }
            }
            return h
        }
        let startRect = slotRects[startIndex]
        guard let draggedRowView = rowViews[startIndex] else { return }

        let neutralRow = draggedRowView as? NeutralSidebarRow
        let draggedCell = draggedRowView.view(atColumn: 0) as? Sidebar.SidebarCell
        neutralRow?.suppressSelection = true
        draggedCell?.forceBlackIcon = true
        draggedRowView.layoutSubtreeIfNeeded()
        draggedRowView.displayIfNeeded()

        guard let snapshot = rowSnapshot(draggedRowView, rect: startRect) else {
            draggedCell?.forceBlackIcon = false
            neutralRow?.suppressSelection = false
            return
        }

        let hostView = window.contentView ?? self
        let startInHost = convert(startRect, to: hostView)
        let startPointInHost = hostView.convert(event.locationInWindow, from: nil)
        let floating = NSImageView(frame: startInHost)
        floating.image = snapshot
        floating.alphaValue = 0.85
        floating.wantsLayer = true
        floating.layer?.shadowColor = NSColor.black.cgColor
        floating.layer?.shadowOpacity = 0.25
        floating.layer?.shadowRadius = 6
        floating.layer?.shadowOffset = CGSize(width: 0, height: -2)
        hostView.addSubview(floating, positioned: .above, relativeTo: nil)
        draggedRowView.alphaValue = 0

        coordinator?.isReordering = true
        let grabOffsetX = startPointInHost.x - startInHost.minX
        let grabOffsetY = startPointInHost.y - startInHost.minY
        var cancelled = false
        let groupTop = slotRects.first!.minY
        let groupBottom = groupTop + blockHeights.reduce(0, +)
        let rowH = startRect.height

        var drag: SidebarDragSession = {
            let any: String? = { if case .playlist(let id) = node.item { return id }; return nil }()
            let folders = Set(groupNode.children.indices.filter { groupNode.children[$0].isFolder })
            return SidebarDragSession(count: siblingRows.count, start: startIndex, playlistID: any,
                                      movable: any != nil && !node.isFolder, folders: folders)
        }()
        var hoveredFolderRow: NeutralSidebarRow?
        var hoveringDevice = false

        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp, .keyDown, .pressure]) {
            if next.type == .pressure { continue }
            if next.type == .keyDown {
                if next.keyCode == 53 { // Escape
                    cancelled = true
                    break
                }
                continue
            }
            if next.type == .leftMouseDragged {
                autoscroll(with: next)
                let pointer = convert(next.locationInWindow, from: nil)
                let pointerInHost = hostView.convert(next.locationInWindow, from: nil)
                floating.frame.origin = NSPoint(x: pointerInHost.x - grabOffsetX, y: pointerInHost.y - grabOffsetY)

                // Geometry only: resolve what is under the pointer; the session decides.
                var proposed: SidebarDragSession.Target = .none
                var line: (y: CGFloat, circleX: CGFloat)?
                var folderRow: NeutralSidebarRow?
                if drag.playlistID != nil,
                   let hitDevice = MediaRailDropBridge.shared.deviceAt(windowPoint: next.locationInWindow) {
                    proposed = .device(hitDevice)
                } else {
                    let horizontalIntent = SidebarRules.isHorizontalIntent(dx: pointer.x - startPoint.x, dy: pointer.y - startPoint.y)
                    let insideX = !horizontalIntent && pointer.x >= bounds.minX && pointer.x <= bounds.maxX
                    if insideX, drag.movable {
                        let hitRow = row(at: NSPoint(x: bounds.midX, y: pointer.y))
                        if hitRow >= 0, let targetNode = item(atRow: hitRow) as? Sidebar.Node {
                            if targetNode !== node, targetNode.isFolder, case .playlist(let fID) = targetNode.item {
                                proposed = .folder(fID)
                                folderRow = rowView(atRow: hitRow, makeIfNecessary: false) as? NeutralSidebarRow
                            } else if let folderParent = parent(forItem: targetNode) as? Sidebar.Node,
                                      folderParent.isFolder, folderParent !== groupNode,
                                      case .playlist(let fID) = folderParent.item {
                                let childRows = folderParent.children.map { row(forItem: $0) }.filter { $0 >= 0 }
                                var childCircleX: CGFloat = 10 + indentationPerLevel
                                if let firstRow = childRows.first,
                                   let childCell = view(atColumn: 0, row: firstRow, makeIfNecessary: false) as? Sidebar.SidebarCell,
                                   let iv = childCell.imageView {
                                    childCircleX = convert(iv.bounds, from: iv).minX - 2
                                }
                                let spans = childRows.map { r -> (minY: Double, maxY: Double) in let rc = rect(ofRow: r); return (Double(rc.minY), Double(rc.maxY)) }
                                if let best = SidebarRules.nearestInsertion(spans: spans, to: pointer.y) {
                                    proposed = .folderGap(folderID: fID, index: best.index)
                                    line = (CGFloat(best.y), childCircleX)
                                }
                            }
                        }
                    }
                    if proposed == .none {
                        let insideGroupY = SidebarRules.isInsideGroup(pointerY: pointer.y, top: groupTop, bottom: groupBottom, rowHeight: rowH, groupIsFolder: groupNode.isFolder)
                        if insideX && insideGroupY {
                            let midY = pointer.y - grabOffsetY + rowH * 0.5
                            let slot = SidebarRules.nearestSlot(midY: midY, heights: drag.slots.map { Double(blockHeights[$0]) }, top: groupTop) ?? drag.current
                            proposed = .group(slot: slot)
                        } else if insideX && groupNode.isFolder && drag.movable,
                                  let playlistsSection = coordinator?.sections.first(where: { $0.title == "Playlists" }) {
                            let sectionRow = row(forItem: playlistsSection)
                            let sectionMinY = sectionRow >= 0 ? rect(ofRow: sectionRow).minY : 0
                            if pointer.y >= sectionMinY {
                                let topNodes = playlistsSection.children
                                let spans = topNodes.compactMap { child -> (minY: Double, maxY: Double)? in
                                    let r = row(forItem: child)
                                    guard r >= 0 else { return nil }
                                    let rc = rect(ofRow: r)
                                    var maxY = rc.maxY
                                    if child.isFolder {
                                        for sub in child.children {
                                            let sr = row(forItem: sub)
                                            if sr >= 0 { maxY = max(maxY, rect(ofRow: sr).maxY) }
                                        }
                                    }
                                    return (Double(rc.minY), Double(maxY))
                                }
                                let best = SidebarRules.nearestInsertion(spans: spans, to: pointer.y)
                                proposed = .topLevelGap(best?.index ?? topNodes.count)
                                line = (best.map { CGFloat($0.y) } ?? groupBottom, 10)
                            }
                        }
                    }
                }

                let reordered = drag.hover(proposed)
                // Draw what the session accepted.
                let onDevice: Bool = { if case .device = drag.target { return true }; return false }()
                if onDevice != hoveringDevice {
                    hoveringDevice = onDevice
                    (onDevice ? NSCursor.dragCopy : NSCursor.arrow).set()
                    MediaRailDropBridge.shared.setHighlighted(onDevice)
                }
                if case .folder = drag.target {} else { folderRow = nil }
                if hoveredFolderRow !== folderRow {
                    hoveredFolderRow?.isMusicDropTarget = false
                    folderRow?.isMusicDropTarget = true
                    hoveredFolderRow = folderRow
                }
                if let line, drag.target != .none {
                    insertionLine.circleX = line.circleX
                    insertionLine.frame = NSRect(x: 0, y: line.y - 4, width: bounds.width, height: 8)
                    insertionLine.isHidden = false
                    addSubview(insertionLine, positioned: .above, relativeTo: nil)
                } else {
                    insertionLine.isHidden = true
                }
                if reordered {
                    animateSiblingRows(slots: drag.slots, draggedSlotValue: startIndex, blockRowViews: blockRowViews, blockHeights: blockHeights, groupTop: groupTop)
                }
            } else if next.type == .leftMouseUp {
                break
            }
        }

        insertionLine.isHidden = true
        hoveredFolderRow?.isMusicDropTarget = false
        NSCursor.arrow.set()
        MediaRailDropBridge.shared.setHighlighted(false)
        if cancelled && !drag.inOriginalOrder {
            var y = groupTop
            for originalIndex in 0..<siblingRows.count {
                if originalIndex == startIndex {
                    y += blockHeights[originalIndex]
                    continue
                }
                for rv in blockRowViews[originalIndex] {
                    rv.frame.origin.y = y
                    y += rv.frame.height
                }
            }
        }

        let drop = drag.finish(cancelled: cancelled)
        let didFolderMove: Bool = { if case .moveToFolder = drop { return true }; return false }()
        floating.removeFromSuperview()
        draggedCell?.forceBlackIcon = false
        neutralRow?.suppressSelection = false
        if !didFolderMove {
            draggedRowView.alphaValue = 1
        }
        coordinator?.isReordering = false
        switch drop {
        case .none:
            break
        case .sendToDevice(let playlistID, let deviceID):
            coordinator?.onSendPlaylistToDevice(playlistID, deviceID)
        case .moveToFolder(let playlistID, let folderID, let index):
            coordinator?.applyLocalFolderMove(playlistID: playlistID, toFolder: folderID, atIndex: index, in: self)
            coordinator?.onMovePlaylistToFolder(playlistID, folderID, index)
        case .reorder:
            SidebarDragSession.apply(drop, to: &groupNode.children)
            coordinator?.commitReorder(group: groupNode, in: self)
        }
        if wasExpandedFolder {
            NSAnimationContext.beginGrouping()
            NSAnimationContext.current.duration = 0
            expandItem(node)
            NSAnimationContext.endGrouping()
        }
    }

    override func keyDown(with event: NSEvent) {
        if (event.keyCode == 36 || event.keyCode == 76), selectedRow >= 0,
           let node = item(atRow: selectedRow) as? Sidebar.Node,
           case .playlist = node.item,
           let cell = view(atColumn: 0, row: selectedRow, makeIfNecessary: false) as? Sidebar.SidebarCell {
            cell.beginInlineEdit()
            return
        }
        if (event.keyCode == 51 || event.keyCode == 117), selectedRow >= 0,
           let node = item(atRow: selectedRow) as? Sidebar.Node,
           case .playlist(let id) = node.item,
           node.subscriptionID != nil {
            coordinator?.onUnsubscribePlaylist(id)
            return
        }
        super.keyDown(with: event)
    }

    private func animateSiblingRows(slots: [Int], draggedSlotValue: Int, blockRowViews: [[NSTableRowView]], blockHeights: [CGFloat], groupTop: CGFloat) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            var y = groupTop
            for originalIndex in slots {
                if originalIndex == draggedSlotValue {
                    y += blockHeights[originalIndex]
                    continue
                }
                for rv in blockRowViews[originalIndex] {
                    rv.animator().frame.origin.y = y
                    y += rv.frame.height
                }
            }
        }
    }

    private func rowSnapshot(_ rowView: NSTableRowView, rect: NSRect) -> NSImage? {
        guard let rep = rowView.bitmapImageRepForCachingDisplay(in: rowView.bounds) else { return nil }
        rowView.cacheDisplay(in: rowView.bounds, to: rep)
        let image = NSImage(size: rect.size)
        image.addRepresentation(rep)
        return image
    }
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
    // The table itself never handles the drag. Its own drop feedback (a rounded shape around the whole
    // row, wider than the row, which no setting turns off in the source-list style) only appears when
    // it validates a drop, so this view answers the drag events directly and draws the one highlight.
    private enum DropTarget {
        case device(String)
        case favorites
        case playlist(String)
    }

    private func dropTarget(for sender: any NSDraggingInfo) -> (row: Int, target: DropTarget)? {
        let row = self.row(at: convert(sender.draggingLocation, from: nil))
        guard row >= 0, let node = item(atRow: row) as? Sidebar.Node,
              let payload = TrackDrag.payload, musicDragPayload(in: sender.draggingPasteboard) == payload,
              !TrackDrag.ids.isEmpty else { return nil }
        switch node.item {
        case .device(let id):
            return (row, .device(id))
        case .favorites:
            return (row, .favorites)
        case .playlist(let id) where !node.isFolder:
            return (row, .playlist(id))
        default:
            return nil
        }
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
