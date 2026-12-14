#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import MacTheme

final class DropInsertionLineView: NSView {
    var circleX: CGFloat = SidebarOutlineStyle.insertionDefaultCircleX {
        didSet { if oldValue != circleX { needsDisplay = true } }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let accent = NSColor.controlAccentColor
        let diameter = SidebarOutlineStyle.insertionCircleDiameter
        let midY = bounds.midY
        let circleRect = NSRect(x: circleX, y: midY - diameter / 2, width: diameter, height: diameter)
        let linePath = NSBezierPath()
        linePath.lineWidth = SidebarOutlineStyle.insertionLineWidth
        linePath.move(to: NSPoint(x: circleRect.maxX, y: midY))
        linePath.line(to: NSPoint(x: bounds.maxX - SidebarOutlineStyle.insertionTrailingInset, y: midY))
        accent.setStroke()
        linePath.stroke()

        let circlePath = NSBezierPath(ovalIn: circleRect)
        circlePath.lineWidth = SidebarOutlineStyle.insertionCircleStrokeWidth
        NSColor.windowBackgroundColor.setFill()
        circlePath.fill()
        accent.setStroke()
        circlePath.stroke()
    }
}

/// Modal reorder and folder-drop drag session for a sidebar row.
@MainActor
final class SidebarRowDrag {
    static func run(
        in outline: MusicDropOutlineView,
        window: NSWindow,
        node: Sidebar.Node,
        groupNode: Sidebar.Node,
        initialRow: Int,
        startPoint: NSPoint,
        eventLocationInWindow: NSPoint,
        wasAlreadySelected: Bool,
        insertionLine: DropInsertionLineView
    ) {
        let session = SidebarRowDrag(outline: outline, window: window, node: node, groupNode: groupNode,
                                     startPoint: startPoint, insertionLine: insertionLine)
        guard session.start(initialRow: initialRow, eventLocationInWindow: eventLocationInWindow,
                            wasAlreadySelected: wasAlreadySelected) else { return }
        session.trackEvents()
        session.finish()
    }

    private let outline: MusicDropOutlineView
    private let window: NSWindow
    private let node: Sidebar.Node
    private let groupNode: Sidebar.Node
    private let startPoint: NSPoint
    private let insertionLine: DropInsertionLineView
    private let hostView: NSView

    private var wasExpandedFolder = false
    private var siblingCount = 0
    private var startIndex = 0
    private var blockRowViews: [[NSTableRowView]] = []
    private var blockHeights: [CGFloat] = []
    private var groupTop: CGFloat = 0
    private var groupBottom: CGFloat = 0
    private var rowHeight: CGFloat = 0
    private var grabOffset: NSPoint = .zero
    private var draggedRowView: NSTableRowView?
    private var draggedCell: Sidebar.SidebarCell?
    private var neutralRow: NeutralSidebarRow?
    private var floating: NSImageView?
    private var drag: SidebarDragSession!
    private var hoveredFolderRow: NeutralSidebarRow?
    private var hoveringDevice = false
    private var cancelled = false

    private init(
        outline: MusicDropOutlineView,
        window: NSWindow,
        node: Sidebar.Node,
        groupNode: Sidebar.Node,
        startPoint: NSPoint,
        insertionLine: DropInsertionLineView
    ) {
        self.outline = outline
        self.window = window
        self.node = node
        self.groupNode = groupNode
        self.startPoint = startPoint
        self.insertionLine = insertionLine
        self.hostView = window.contentView ?? outline
    }

    // MARK: Lifecycle

    private func start(initialRow: Int, eventLocationInWindow: NSPoint, wasAlreadySelected: Bool) -> Bool {
        var clickedRow = initialRow
        if wasAlreadySelected, let item = node.item {
            outline.coordinator?.suppressedSelectionItem = item
            outline.coordinator?.isSyncingSelection = true
            outline.deselectAll(nil)
            outline.coordinator?.isSyncingSelection = false
        }

        wasExpandedFolder = node.isFolder && outline.isItemExpanded(node)
        if wasExpandedFolder {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = SidebarOutlineStyle.folderCollapseDuration
                context.allowsImplicitAnimation = true
                outline.animator().collapseItem(node)
            }
            let refreshed = outline.row(forItem: node)
            if refreshed >= 0 { clickedRow = refreshed }
        }

        let siblingRows = groupNode.children.compactMap { child -> Int? in
            let r = outline.row(forItem: child)
            return r >= 0 ? r : nil
        }
        guard siblingRows.count == groupNode.children.count,
              let index = siblingRows.firstIndex(of: clickedRow),
              let rowView = outline.rowView(atRow: siblingRows[index], makeIfNecessary: true) else { return false }

        siblingCount = siblingRows.count
        startIndex = index
        let startRect = outline.rect(ofRow: siblingRows[index])
        let firstRect = outline.rect(ofRow: siblingRows[0])
        measureSiblingBlocks()

        draggedRowView = rowView
        neutralRow = rowView as? NeutralSidebarRow
        draggedCell = rowView.view(atColumn: 0) as? Sidebar.SidebarCell
        neutralRow?.suppressSelection = true
        draggedCell?.forceBlackIcon = true
        rowView.layoutSubtreeIfNeeded()
        rowView.displayIfNeeded()

        guard let snapshot = Self.rowSnapshot(rowView, rect: startRect) else {
            draggedCell?.forceBlackIcon = false
            neutralRow?.suppressSelection = false
            return false
        }

        let startInHost = outline.convert(startRect, to: hostView)
        let startPointInHost = hostView.convert(eventLocationInWindow, from: nil)
        let imageView = Self.makeFloatingImageView(snapshot: snapshot, frame: startInHost)
        hostView.addSubview(imageView, positioned: .above, relativeTo: nil)
        floating = imageView
        rowView.alphaValue = 0

        outline.coordinator?.isReordering = true
        grabOffset = NSPoint(x: startPointInHost.x - startInHost.minX, y: startPointInHost.y - startInHost.minY)
        groupTop = firstRect.minY
        groupBottom = groupTop + blockHeights.reduce(0, +)
        rowHeight = startRect.height

        let playlistID: String? = { if case .playlist(let id) = node.item { return id }; return nil }()
        let folders = Set(groupNode.children.indices.filter { groupNode.children[$0].isFolder })
        drag = SidebarDragSession(count: siblingCount, start: startIndex, playlistID: playlistID,
                                  movable: playlistID != nil && !node.isFolder, folders: folders)
        return true
    }

    private func trackEvents() {
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp, .keyDown, .pressure]) {
            if next.type == .pressure { continue }
            if next.type == .keyDown {
                if next.keyCode == SidebarOutlineStyle.escapeKeyCode {
                    cancelled = true
                    break
                }
                continue
            }
            if next.type == .leftMouseUp { break }
            followPointer(with: next)
        }
    }

    private func followPointer(with event: NSEvent) {
        outline.autoscroll(with: event)
        let pointer = outline.convert(event.locationInWindow, from: nil)
        let pointerInHost = hostView.convert(event.locationInWindow, from: nil)
        floating?.frame.origin = NSPoint(x: pointerInHost.x - grabOffset.x, y: pointerInHost.y - grabOffset.y)

        let hit = resolveTarget(pointer: pointer, windowPoint: event.locationInWindow)
        let reordered = drag.hover(hit.target)
        showFeedback(folderRow: hit.folderRow, line: hit.line, reordered: reordered)
    }

    private func finish() {
        insertionLine.isHidden = true
        hoveredFolderRow?.isMusicDropTarget = false
        NSCursor.arrow.set()
        MediaRailDropBridge.shared.setHighlighted(false)
        if cancelled && !drag.inOriginalOrder { restoreOriginalOrder() }

        let drop = drag.finish(cancelled: cancelled)
        let didFolderMove: Bool = { if case .moveToFolder = drop { return true }; return false }()
        floating?.removeFromSuperview()
        draggedCell?.forceBlackIcon = false
        neutralRow?.suppressSelection = false
        if !didFolderMove { draggedRowView?.alphaValue = 1 }
        outline.coordinator?.isReordering = false

        switch drop {
        case .none:
            break
        case .sendToDevice(let playlistID, let deviceID):
            outline.coordinator?.onSendPlaylistToDevice(playlistID, deviceID)
        case .moveToFolder(let playlistID, let folderID, let index):
            outline.coordinator?.applyLocalFolderMove(playlistID: playlistID, toFolder: folderID, atIndex: index, in: outline)
            outline.coordinator?.onMovePlaylistToFolder(playlistID, folderID, index)
        case .reorder:
            SidebarDragSession.apply(drop, to: &groupNode.children)
            outline.coordinator?.commitReorder(group: groupNode, in: outline)
        }
        if wasExpandedFolder {
            NSAnimationContext.beginGrouping()
            NSAnimationContext.current.duration = 0
            outline.expandItem(node)
            NSAnimationContext.endGrouping()
        }
    }

    // MARK: Geometry & Target Resolution

    private func measureSiblingBlocks() {
        blockRowViews = []
        blockHeights = []
        blockRowViews.reserveCapacity(groupNode.children.count)
        blockHeights.reserveCapacity(groupNode.children.count)
        for child in groupNode.children {
            var rows: [Int] = []
            let r = outline.row(forItem: child)
            if r >= 0 { rows.append(r) }
            if child.isFolder && outline.isItemExpanded(child) {
                for sub in child.children {
                    let sr = outline.row(forItem: sub)
                    if sr >= 0 { rows.append(sr) }
                }
            }
            blockRowViews.append(rows.compactMap { outline.rowView(atRow: $0, makeIfNecessary: true) })
            blockHeights.append(rows.reduce(0) { $0 + outline.rect(ofRow: $1).height })
        }
    }

    private func resolveTarget(
        pointer: NSPoint,
        windowPoint: NSPoint
    ) -> (target: SidebarDragSession.Target, line: (y: CGFloat, circleX: CGFloat)?, folderRow: NeutralSidebarRow?) {
        if drag.playlistID != nil,
           let hitDevice = MediaRailDropBridge.shared.deviceAt(windowPoint: windowPoint) {
            return (.device(hitDevice), nil, nil)
        }
        let horizontalIntent = SidebarRules.isHorizontalIntent(dx: pointer.x - startPoint.x, dy: pointer.y - startPoint.y)
        let insideX = !horizontalIntent && pointer.x >= outline.bounds.minX && pointer.x <= outline.bounds.maxX
        guard insideX else { return (.none, nil, nil) }

        if drag.movable, let folderHit = resolveFolderTarget(pointer: pointer) {
            return folderHit
        }
        let insideGroupY = SidebarRules.isInsideGroup(pointerY: pointer.y, top: groupTop, bottom: groupBottom,
                                                      rowHeight: rowHeight, groupIsFolder: groupNode.isFolder)
        if insideGroupY {
            let midY = pointer.y - grabOffset.y + rowHeight * 0.5
            let slot = SidebarRules.nearestSlot(midY: midY, heights: drag.slots.map { Double(blockHeights[$0]) },
                                                top: groupTop) ?? drag.current
            return (.group(slot: slot), nil, nil)
        }
        if groupNode.isFolder && drag.movable, let topHit = resolveTopLevelGap(pointer: pointer) {
            return topHit
        }
        return (.none, nil, nil)
    }

    private func resolveFolderTarget(
        pointer: NSPoint
    ) -> (target: SidebarDragSession.Target, line: (y: CGFloat, circleX: CGFloat)?, folderRow: NeutralSidebarRow?)? {
        let hitRow = outline.row(at: NSPoint(x: outline.bounds.midX, y: pointer.y))
        guard hitRow >= 0, let targetNode = outline.item(atRow: hitRow) as? Sidebar.Node else { return nil }

        if targetNode !== node, targetNode.isFolder, case .playlist(let folderID) = targetNode.item {
            let rowView = outline.rowView(atRow: hitRow, makeIfNecessary: false) as? NeutralSidebarRow
            return (.folder(folderID), nil, rowView)
        }
        guard let folderParent = outline.parent(forItem: targetNode) as? Sidebar.Node,
              folderParent.isFolder, folderParent !== groupNode,
              case .playlist(let folderID) = folderParent.item else { return nil }

        let childRows = folderParent.children.map { outline.row(forItem: $0) }.filter { $0 >= 0 }
        var childCircleX = CGFloat(SidebarOutlineStyle.insertionDefaultCircleX) + outline.indentationPerLevel
        if let firstRow = childRows.first,
           let childCell = outline.view(atColumn: 0, row: firstRow, makeIfNecessary: false) as? Sidebar.SidebarCell,
           let iv = childCell.imageView {
            childCircleX = outline.convert(iv.bounds, from: iv).minX - 2
        }
        let spans = childRows.map { r -> (minY: Double, maxY: Double) in
            let rc = outline.rect(ofRow: r)
            return (Double(rc.minY), Double(rc.maxY))
        }
        guard let best = SidebarRules.nearestInsertion(spans: spans, to: pointer.y) else { return nil }
        return (.folderGap(folderID: folderID, index: best.index), (CGFloat(best.y), childCircleX), nil)
    }

    private func resolveTopLevelGap(
        pointer: NSPoint
    ) -> (target: SidebarDragSession.Target, line: (y: CGFloat, circleX: CGFloat)?, folderRow: NeutralSidebarRow?)? {
        guard let playlistsSection = outline.coordinator?.sections.first(where: { $0.title == "Playlists" }) else { return nil }
        let sectionRow = outline.row(forItem: playlistsSection)
        let sectionMinY = sectionRow >= 0 ? outline.rect(ofRow: sectionRow).minY : 0
        guard pointer.y >= sectionMinY else { return nil }

        let topNodes = playlistsSection.children
        let spans = topNodes.compactMap { child -> (minY: Double, maxY: Double)? in
            let r = outline.row(forItem: child)
            guard r >= 0 else { return nil }
            let rc = outline.rect(ofRow: r)
            var maxY = rc.maxY
            if child.isFolder {
                for sub in child.children {
                    let sr = outline.row(forItem: sub)
                    if sr >= 0 { maxY = max(maxY, outline.rect(ofRow: sr).maxY) }
                }
            }
            return (Double(rc.minY), Double(maxY))
        }
        let best = SidebarRules.nearestInsertion(spans: spans, to: pointer.y)
        let lineY = best.map { CGFloat($0.y) } ?? groupBottom
        return (.topLevelGap(best?.index ?? topNodes.count), (lineY, CGFloat(SidebarOutlineStyle.insertionDefaultCircleX)), nil)
    }

    // MARK: Visual Feedback

    private func showFeedback(folderRow: NeutralSidebarRow?, line: (y: CGFloat, circleX: CGFloat)?, reordered: Bool) {
        let onDevice: Bool = { if case .device = drag.target { return true }; return false }()
        if onDevice != hoveringDevice {
            hoveringDevice = onDevice
            (onDevice ? NSCursor.dragCopy : NSCursor.arrow).set()
            MediaRailDropBridge.shared.setHighlighted(onDevice)
        }
        let activeFolderRow: NeutralSidebarRow? = {
            if case .folder = drag.target { return folderRow }
            return nil
        }()
        if hoveredFolderRow !== activeFolderRow {
            hoveredFolderRow?.isMusicDropTarget = false
            activeFolderRow?.isMusicDropTarget = true
            hoveredFolderRow = activeFolderRow
        }
        if let line, drag.target != .none {
            let lineH = SidebarOutlineStyle.insertionViewHeight
            insertionLine.circleX = line.circleX
            insertionLine.frame = NSRect(x: 0, y: line.y - lineH / 2, width: outline.bounds.width, height: lineH)
            insertionLine.isHidden = false
            outline.addSubview(insertionLine, positioned: .above, relativeTo: nil)
        } else {
            insertionLine.isHidden = true
        }
        if reordered { animateSiblingRows() }
    }

    private func animateSiblingRows() {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = SidebarOutlineStyle.reorderSlideDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layoutSiblingRows(slots: drag.slots, animated: true)
        }
    }

    private func restoreOriginalOrder() {
        layoutSiblingRows(slots: Array(0..<siblingCount), animated: false)
    }

    private func layoutSiblingRows(slots: [Int], animated: Bool) {
        var y = groupTop
        for originalIndex in slots {
            if originalIndex == startIndex {
                y += blockHeights[originalIndex]
                continue
            }
            for rv in blockRowViews[originalIndex] {
                if animated {
                    rv.animator().frame.origin.y = y
                } else {
                    rv.frame.origin.y = y
                }
                y += rv.frame.height
            }
        }
    }

    private static func makeFloatingImageView(snapshot: NSImage, frame: NSRect) -> NSImageView {
        let floating = NSImageView(frame: frame)
        floating.image = snapshot
        floating.alphaValue = SidebarOutlineStyle.floatingAlpha
        floating.wantsLayer = true
        floating.layer?.shadowColor = NSColor.black.cgColor
        floating.layer?.shadowOpacity = SidebarOutlineStyle.floatingShadowOpacity
        floating.layer?.shadowRadius = SidebarOutlineStyle.floatingShadowRadius
        floating.layer?.shadowOffset = CGSize(width: 0, height: SidebarOutlineStyle.floatingShadowOffsetY)
        return floating
    }

    private static func rowSnapshot(_ rowView: NSTableRowView, rect: NSRect) -> NSImage? {
        guard let rep = rowView.bitmapImageRepForCachingDisplay(in: rowView.bounds) else { return nil }
        rowView.cacheDisplay(in: rowView.bounds, to: rep)
        let image = NSImage(size: rect.size)
        image.addRepresentation(rep)
        return image
    }
}
#endif
