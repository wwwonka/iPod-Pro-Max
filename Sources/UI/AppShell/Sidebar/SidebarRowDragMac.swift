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

/// Runs a modal reorder/folder-move drag for a sidebar row, leaving `MusicDropOutlineView` free of
/// transient drag geometry and floating-snapshot state.
@MainActor
enum SidebarRowDrag {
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
        var clickedRow = initialRow
        if wasAlreadySelected, let item = node.item {
            outline.coordinator?.suppressedSelectionItem = item
            outline.coordinator?.isSyncingSelection = true
            outline.deselectAll(nil)
            outline.coordinator?.isSyncingSelection = false
        }

        let wasExpandedFolder = node.isFolder && outline.isItemExpanded(node)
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
              let startIndex = siblingRows.firstIndex(of: clickedRow) else { return }

        let slotRects = siblingRows.map { outline.rect(ofRow: $0) }
        let rowViews = siblingRows.map { outline.rowView(atRow: $0, makeIfNecessary: true) }
        let (blockRowViews, blockHeights) = siblingBlocks(in: outline, children: groupNode.children)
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

        let hostView = window.contentView ?? outline
        let startInHost = outline.convert(startRect, to: hostView)
        let startPointInHost = hostView.convert(eventLocationInWindow, from: nil)
        let floating = makeFloatingImageView(snapshot: snapshot, frame: startInHost)
        hostView.addSubview(floating, positioned: .above, relativeTo: nil)
        draggedRowView.alphaValue = 0

        outline.coordinator?.isReordering = true
        let grabOffset = NSPoint(x: startPointInHost.x - startInHost.minX, y: startPointInHost.y - startInHost.minY)
        let groupTop = slotRects.first!.minY
        let groupBottom = groupTop + blockHeights.reduce(0, +)
        let rowH = startRect.height

        var drag: SidebarDragSession = {
            let playlistID: String? = { if case .playlist(let id) = node.item { return id }; return nil }()
            let folders = Set(groupNode.children.indices.filter { groupNode.children[$0].isFolder })
            return SidebarDragSession(count: siblingRows.count, start: startIndex, playlistID: playlistID,
                                      movable: playlistID != nil && !node.isFolder, folders: folders)
        }()

        var cancelled = false
        var hoveredFolderRow: NeutralSidebarRow?
        var hoveringDevice = false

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

            outline.autoscroll(with: next)
            let pointer = outline.convert(next.locationInWindow, from: nil)
            let pointerInHost = hostView.convert(next.locationInWindow, from: nil)
            floating.frame.origin = NSPoint(x: pointerInHost.x - grabOffset.x, y: pointerInHost.y - grabOffset.y)

            let hit = resolveTarget(
                in: outline,
                drag: drag,
                node: node,
                groupNode: groupNode,
                pointer: pointer,
                startPoint: startPoint,
                windowPoint: next.locationInWindow,
                grabOffsetY: grabOffset.y,
                groupTop: groupTop,
                groupBottom: groupBottom,
                rowH: rowH,
                blockHeights: blockHeights
            )
            let reordered = drag.hover(hit.target)

            let onDevice: Bool = { if case .device = drag.target { return true }; return false }()
            if onDevice != hoveringDevice {
                hoveringDevice = onDevice
                (onDevice ? NSCursor.dragCopy : NSCursor.arrow).set()
                MediaRailDropBridge.shared.setHighlighted(onDevice)
            }
            let activeFolderRow: NeutralSidebarRow? = {
                if case .folder = drag.target { return hit.folderRow }
                return nil
            }()
            if hoveredFolderRow !== activeFolderRow {
                hoveredFolderRow?.isMusicDropTarget = false
                activeFolderRow?.isMusicDropTarget = true
                hoveredFolderRow = activeFolderRow
            }
            if let line = hit.line, drag.target != .none {
                let lineH = SidebarOutlineStyle.insertionViewHeight
                insertionLine.circleX = line.circleX
                insertionLine.frame = NSRect(x: 0, y: line.y - lineH / 2, width: outline.bounds.width, height: lineH)
                insertionLine.isHidden = false
                outline.addSubview(insertionLine, positioned: .above, relativeTo: nil)
            } else {
                insertionLine.isHidden = true
            }
            if reordered {
                animateSiblingRows(slots: drag.slots, draggedSlotValue: startIndex,
                                   blockRowViews: blockRowViews, blockHeights: blockHeights, groupTop: groupTop)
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
        if !didFolderMove { draggedRowView.alphaValue = 1 }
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

    private static func siblingBlocks(
        in outline: NSOutlineView,
        children: [Sidebar.Node]
    ) -> (rowViews: [[NSTableRowView]], heights: [CGFloat]) {
        let rowViews: [[NSTableRowView]] = children.map { child in
            var rows: [Int] = []
            let r = outline.row(forItem: child)
            if r >= 0 { rows.append(r) }
            if child.isFolder && outline.isItemExpanded(child) {
                for sub in child.children {
                    let sr = outline.row(forItem: sub)
                    if sr >= 0 { rows.append(sr) }
                }
            }
            return rows.compactMap { outline.rowView(atRow: $0, makeIfNecessary: true) }
        }
        let heights: [CGFloat] = children.map { child in
            var h: CGFloat = 0
            let r = outline.row(forItem: child)
            if r >= 0 { h += outline.rect(ofRow: r).height }
            if child.isFolder && outline.isItemExpanded(child) {
                for sub in child.children {
                    let sr = outline.row(forItem: sub)
                    if sr >= 0 { h += outline.rect(ofRow: sr).height }
                }
            }
            return h
        }
        return (rowViews, heights)
    }

    private static func resolveTarget(
        in outline: MusicDropOutlineView,
        drag: SidebarDragSession,
        node: Sidebar.Node,
        groupNode: Sidebar.Node,
        pointer: NSPoint,
        startPoint: NSPoint,
        windowPoint: NSPoint,
        grabOffsetY: CGFloat,
        groupTop: CGFloat,
        groupBottom: CGFloat,
        rowH: CGFloat,
        blockHeights: [CGFloat]
    ) -> (target: SidebarDragSession.Target, line: (y: CGFloat, circleX: CGFloat)?, folderRow: NeutralSidebarRow?) {
        if drag.playlistID != nil,
           let hitDevice = MediaRailDropBridge.shared.deviceAt(windowPoint: windowPoint) {
            return (.device(hitDevice), nil, nil)
        }
        let horizontalIntent = SidebarRules.isHorizontalIntent(dx: pointer.x - startPoint.x, dy: pointer.y - startPoint.y)
        let insideX = !horizontalIntent && pointer.x >= outline.bounds.minX && pointer.x <= outline.bounds.maxX
        if insideX, drag.movable {
            let hitRow = outline.row(at: NSPoint(x: outline.bounds.midX, y: pointer.y))
            if hitRow >= 0, let targetNode = outline.item(atRow: hitRow) as? Sidebar.Node {
                if targetNode !== node, targetNode.isFolder, case .playlist(let fID) = targetNode.item {
                    let rowView = outline.rowView(atRow: hitRow, makeIfNecessary: false) as? NeutralSidebarRow
                    return (.folder(fID), nil, rowView)
                }
                if let folderParent = outline.parent(forItem: targetNode) as? Sidebar.Node,
                   folderParent.isFolder, folderParent !== groupNode,
                   case .playlist(let fID) = folderParent.item {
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
                    if let best = SidebarRules.nearestInsertion(spans: spans, to: pointer.y) {
                        return (.folderGap(folderID: fID, index: best.index), (CGFloat(best.y), childCircleX), nil)
                    }
                }
            }
        }
        let insideGroupY = SidebarRules.isInsideGroup(pointerY: pointer.y, top: groupTop, bottom: groupBottom,
                                                      rowHeight: rowH, groupIsFolder: groupNode.isFolder)
        if insideX && insideGroupY {
            let midY = pointer.y - grabOffsetY + rowH * 0.5
            let slot = SidebarRules.nearestSlot(midY: midY, heights: drag.slots.map { Double(blockHeights[$0]) },
                                                top: groupTop) ?? drag.current
            return (.group(slot: slot), nil, nil)
        }
        if insideX && groupNode.isFolder && drag.movable,
           let playlistsSection = outline.coordinator?.sections.first(where: { $0.title == "Playlists" }) {
            let sectionRow = outline.row(forItem: playlistsSection)
            let sectionMinY = sectionRow >= 0 ? outline.rect(ofRow: sectionRow).minY : 0
            if pointer.y >= sectionMinY {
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
        }
        return (.none, nil, nil)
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

    private static func animateSiblingRows(
        slots: [Int],
        draggedSlotValue: Int,
        blockRowViews: [[NSTableRowView]],
        blockHeights: [CGFloat],
        groupTop: CGFloat
    ) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = SidebarOutlineStyle.reorderSlideDuration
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

    private static func rowSnapshot(_ rowView: NSTableRowView, rect: NSRect) -> NSImage? {
        guard let rep = rowView.bitmapImageRepForCachingDisplay(in: rowView.bounds) else { return nil }
        rowView.cacheDisplay(in: rowView.bounds, to: rep)
        let image = NSImage(size: rect.size)
        image.addRepresentation(rep)
        return image
    }
}
#endif
