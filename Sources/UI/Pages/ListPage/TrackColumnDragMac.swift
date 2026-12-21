#if canImport(AppKitBackend)
import AppKit
import AppLogic
import MacTheme
import QuartzCore

/// Drags one column by its title: `TrackColumnDrag` decides, this shifts the titles and the cells
/// together. The shifts are animations only, so the real layout never changes before the drop.
@MainActor
final class TrackColumnDragMac {
    private static let key = "columnDrag"
    private static let path = "transform.translation.x"
    /// Left to AppKit on each side of a divider, to resize.
    private static let resizeMargin: CGFloat = 3

    private let header: TranslucentHeaderView
    private let table: NSTableView
    private let coordinator: TrackTable.Coordinator
    private let column: NSTableColumn
    private var drag: TrackColumnDrag
    private(set) var isDragging = false

    /// Nil over anything but a movable title: AppKit handles that press.
    init?(at point: NSPoint, in header: TranslucentHeaderView) {
        let index = header.column(at: point)
        guard let table = header.tableView, let coordinator = table.delegate as? TrackTable.Coordinator, coordinator.isActive,
              table.tableColumns.indices.contains(index), let id = table.tableColumns[index].trackSpec?.id,
              header.headerRect(ofColumn: index).insetBy(dx: Self.resizeMargin, dy: 0).contains(point),
              let drag = TrackColumnDrag(id, in: Self.slots(of: table)) else { return nil }
        self.header = header
        self.table = table
        self.coordinator = coordinator
        self.column = table.tableColumns[index]
        self.drag = drag
    }

    private static func slots(of table: NSTableView) -> [TrackColumnDrag.Slot] {
        table.tableColumns.enumerated().compactMap { index, column in
            guard !column.isHidden, let spec = column.trackSpec, spec.sortKind != nil else { return nil }
            let rect = table.rect(ofColumn: index)
            return .init(id: spec.id, minX: rect.minX, width: rect.width)
        }
    }

    /// Runs until the button is released, like AppKit's own header tracking.
    func track(from event: NSEvent) {
        track(from: event) { [header] in
            header.window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp, .keyDown], until: .distantFuture,
                                     inMode: .eventTracking, dequeue: true)
        }
    }

    func track(from event: NSEvent, next: () -> NSEvent?) {
        let start = event.locationInWindow.x
        var cancelled = false
        while let next = next() {
            if next.type == .leftMouseUp {
                if cancelled { return }
                if isDragging { drop() } else { coordinator.tableView(table, didClick: column) }
                return
            }
            if cancelled { continue }
            if next.type == .keyDown {
                if next.keyCode == 53 { cancel(); cancelled = true }
            } else if !move(by: next.locationInWindow.x - start) {
                cancelled = true
            }
        }
        if !cancelled { cancel() }
    }

    /// False, and cancelled, when the list changed under the drag.
    @discardableResult
    func move(by distance: CGFloat) -> Bool {
        guard isDragging || abs(distance) >= TrackColumnDrag.threshold else { return true }
        guard coordinator.isActive, Self.slots(of: table) == drag.slots else { cancel(); return false }
        isDragging = true
        header.columnDrag = self
        drag.move(by: distance)
        show()
        return true
    }

    func drop() {
        guard isDragging else { return }
        guard coordinator.isActive, Self.slots(of: table) == drag.slots else { cancel(); return }
        settle {
            guard case let .before(anchor) = drag.landing else { return }
            AppModel.shared.appearance.insertColumn(drag.slots[drag.source].id, before: anchor, for: coordinator.listKind)
        }
    }

    func cancel() {
        guard isDragging else { return }
        settle {}
    }

    // MARK: Drawing

    /// The title and visible cells of every movable column.
    private func eachColumn(_ body: (NSTableColumn, [NSView]) -> Void) {
        var rows: [NSTableRowView] = []
        table.enumerateAvailableRowViews { view, _ in rows.append(view) }
        for (index, column) in table.tableColumns.enumerated() where !column.isHidden && column.trackSpec?.sortKind != nil {
            body(column, ([header.titleView(of: column)] + rows.map { $0.view(atColumn: index) as? NSView }).compactMap { $0 })
        }
    }

    private func show() {
        let offsets = drag.offsets, leading = drag.leading
        eachColumn { column, views in
            let offset = CGFloat(offsets[column.trackSpec?.id ?? ""] ?? 0)
            let isDragged = column === self.column
            for view in views {
                if view.layer == nil { view.wantsLayer = true }
                guard let layer = view.layer else { continue }
                view.alphaValue = isDragged ? 1 : TrackTableGeometry.dragNeighborOpacity
                layer.zPosition = isDragged ? 1 : 0
                let current = layer.animation(forKey: Self.key) as? CABasicAnimation
                guard (current?.toValue as? CGFloat ?? 0) != offset else { continue }
                let slide = CABasicAnimation(keyPath: Self.path)
                slide.fromValue = isDragged || Self.reducesMotion ? offset : Self.shift(of: layer)
                slide.toValue = offset
                slide.duration = isDragged || Self.reducesMotion ? 0 : TrackTableGeometry.columnSlide
                slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
                slide.fillMode = .forwards
                slide.isRemovedOnCompletion = false
                layer.add(slide, forKey: Self.key)
            }
        }
        // Only when no fixed column comes first.
        if table.tableColumns.first(where: { !$0.isHidden })?.trackSpec?.sortKind != nil {
            header.setLeading(table.tableColumns.first { $0.trackSpec?.id == leading })
        }
    }

    /// Ends the drag, applies `change`, then brings every column from where it was seen to its place.
    private func settle(_ change: () -> Void) {
        var seen: [NSTableColumn: CGFloat] = [:]
        eachColumn { column, views in
            let shift = column === self.column ? CGFloat(drag.offset) : views.first?.layer.map(Self.shift) ?? 0
            seen[column] = table.rect(ofColumn: table.tableColumns.firstIndex(of: column)!).minX + shift
        }
        isDragging = false
        header.columnDrag = nil
        // The drag already showed the move: AppKit must not play it again from the old places.
        TrackTable.withoutColumnSlides {
            change()
            header.placeTitles()
            table.layoutSubtreeIfNeeded()
        }
        eachColumn { column, views in
            let start = seen[column].map { $0 - table.rect(ofColumn: table.tableColumns.firstIndex(of: column)!).minX } ?? 0
            for view in views {
                view.alphaValue = 1
                guard let layer = view.layer else { continue }
                layer.zPosition = 0
                layer.removeAnimation(forKey: Self.key)
                guard !Self.reducesMotion, abs(start) > 0.5 else { continue }
                let slide = CABasicAnimation(keyPath: Self.path)
                slide.fromValue = start
                slide.toValue = 0
                slide.duration = TrackTableGeometry.columnSlide
                slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
                layer.add(slide, forKey: Self.key)
            }
        }
    }

    private static func shift(of layer: CALayer) -> CGFloat {
        guard layer.animation(forKey: key) != nil else { return 0 }
        return layer.presentation()?.value(forKeyPath: path) as? CGFloat ?? 0
    }

    private static var reducesMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
}
#endif
