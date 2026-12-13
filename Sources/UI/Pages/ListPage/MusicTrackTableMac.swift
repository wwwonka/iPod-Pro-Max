#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import Foundation
import iPodKit
import MediaKit
import SwiftCrossUI

/// Translucent rounded card/selection row backed by one CALayer for zero CPU rasterization while scrolling.
final class RoundedTrackRowView: NSTableRowView {
    private let cardLayer = CALayer()
    var isCard = false { didSet { if isCard != oldValue { updateCardAppearance() } } }
    var fillsFullRow = false {
        didSet {
            guard fillsFullRow != oldValue else { return }
            cardLayer.cornerRadius = fillsFullRow ? 0 : 6
            needsLayout = true
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        cardLayer.cornerRadius = 6
        if #available(macOS 10.15, *) { cardLayer.cornerCurve = .continuous }
        layer?.addSublayer(cardLayer)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isSelected: Bool {
        didSet {
            if isSelected != oldValue {
                updateCardAppearance()
                updateSyncCellContext()
            }
        }
    }
    var isHovered = false {
        didSet {
            if isHovered != oldValue {
                updateSyncCellContext()
            }
        }
    }
    override var isEmphasized: Bool {
        didSet {
            if isEmphasized != oldValue {
                updateCardAppearance()
                updateSyncCellContext()
            }
        }
    }

    private func updateSyncCellContext() {
        for view in subviews {
            if let syncCell = view as? SyncTrackCell {
                syncCell.updateContext(hovered: isHovered, selected: isSelected, emphasized: isEmphasized)
            }
        }
    }
    override var selectionHighlightStyle: NSTableView.SelectionHighlightStyle {
        didSet { if selectionHighlightStyle != oldValue { updateCardAppearance() } }
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateCardAppearance()
    }
    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cardLayer.frame = fillsFullRow ? bounds : bounds.insetBy(dx: 6, dy: 1)
        CATransaction.commit()
    }
    override func drawBackground(in dirtyRect: NSRect) {}
    override func drawSelection(in dirtyRect: NSRect) {}

    private func updateCardAppearance() {
        let saved = NSAppearance.current
        NSAppearance.current = effectiveAppearance
        defer { NSAppearance.current = saved }
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let color: CGColor?
        if isSelected && selectionHighlightStyle != .none {
            color = trackSelectionColor(emphasized: isEmphasized).cgColor
        } else if isCard {
            color = (isDark
                ? NSColor.white.withAlphaComponent(0.038)
                : NSColor.black.withAlphaComponent(0.032)).cgColor
        } else {
            color = nil
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cardLayer.backgroundColor = color
        CATransaction.commit()
    }
}

class MusicTrackTable: NSTableView {
    override var isOpaque: Bool { false }
    override func drawBackground(inClipRect clipRect: NSRect) {}
    weak var coordinator: TrackTable.Coordinator?
    private(set) var hoveredRow = -1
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
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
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

    override func menu(for event: NSEvent) -> NSMenu? {
        menuForRow(row(at: convert(event.locationInWindow, from: nil)))
    }
    func menuForRow(_ clicked: Int) -> NSMenu? {
        guard let coordinator, coordinator.isActive, coordinator.rows.indices.contains(clicked) else { return nil }
        let clickedRow = coordinator.rows[clicked]
        if clickedRow.path == nil {
            guard let key = clickedRow.subscriptionKey, let subPlaylistID = coordinator.subscriptionPlaylistID else { return nil }
            if !selectedRowIndexes.contains(clicked) { selectRowIndexes(IndexSet(integer: clicked), byExtendingSelection: false) }
            let menu = NSMenu()
            if let state = coordinator.subscriptionStates[key] {
                switch state {
                case .failed, .notFound, .noDownloadSource:
                    let retry = NSMenuItem(title: "Try Again", action: #selector(retrySubscribedSelection(_:)), keyEquivalent: "")
                    retry.representedObject = [subPlaylistID, key]
                    retry.target = self
                    menu.addItem(retry)
                default: break
                }
            }
            let copy = NSMenuItem(title: "Copy Song Info", action: #selector(copySongInfo(_:)), keyEquivalent: "")
            copy.representedObject = clickedRow.artist.isEmpty ? clickedRow.title : "\(clickedRow.artist) - \(clickedRow.title)"
            copy.target = self
            menu.addItem(copy)
            if coordinator.currentPlaylistID != nil {
                menu.addItem(.separator())
                let remove = NSMenuItem(title: coordinator.removeTitle, action: #selector(removeFromPlaylist), keyEquivalent: "")
                remove.target = self
                menu.addItem(remove)
            }
            return menu
        }
        if !selectedRowIndexes.contains(clicked) { selectRowIndexes(IndexSet(integer: clicked), byExtendingSelection: false) }
        let menu = NSMenu()
        if selectedRowIndexes.count == 1 {
            let play = NSMenuItem(title: "Play", action: #selector(playSelection), keyEquivalent: "")
            play.target = self
            menu.addItem(play)
            menu.addItem(.separator())
        }
        for (title, action) in [("Play Next", #selector(playNext)), ("Add to Queue", #selector(addToQueue))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: ""); item.target = self; menu.addItem(item)
        }
        let targetPlaylists = coordinator.playlists.filter { !$0.isFolder && $0.id != coordinator.currentPlaylistID }
        if !targetPlaylists.isEmpty {
            let parent = NSMenuItem(title: "Add to Playlist", action: nil, keyEquivalent: "")
            let choices = NSMenu()
            for playlist in targetPlaylists {
                let sourceSuffix = playlist.subscriptionID.flatMap { _ in
                    SubscriptionController.shared.subscription(forPlaylistID: playlist.id)?.sourceName
                }
                let title = sourceSuffix.map { "\(playlist.name) (\($0))" } ?? playlist.name
                let item = NSMenuItem(title: title, action: #selector(addToPlaylist(_:)), keyEquivalent: "")
                item.representedObject = playlist.id
                item.target = self
                choices.addItem(item)
            }
            parent.submenu = choices
            menu.addItem(parent)
        }
        if coordinator.currentPlaylistID != nil {
            let remove = NSMenuItem(title: coordinator.removeTitle, action: #selector(removeFromPlaylist), keyEquivalent: "")
            remove.target = self
            menu.addItem(remove)
        }
        let reveal = NSMenuItem(title: "Reveal in Finder", action: #selector(revealSelection), keyEquivalent: "")
        reveal.target = self
        menu.addItem(reveal)
        if selectedRowIndexes.count >= 1 {
            let rows = selectedRowIndexes.compactMap { coordinator.rows.indices.contains($0) ? coordinator.rows[$0] : nil }
            if let batch = BatchLookupCommand.menuItem(for: rows) {
                menu.addItem(.separator())
                menu.addItem(batch)
            }
            let title = TrackInfoSelection.title(count: selectedRowIndexes.count)
            let info = NSMenuItem(title: title, action: #selector(showTrackInfo), keyEquivalent: "")
            info.target = self
            menu.addItem(info)
        }
        return menu
    }

    @objc private func retrySubscribedSelection(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [String], pair.count == 2 else { return }
        coordinator?.onRetrySubscribedTrack?(pair[0], pair[1])
    }

    @objc private func copySongInfo(_ sender: NSMenuItem) {
        guard let info = sender.representedObject as? String else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(info, forType: .string)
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

    @objc private func playSelection() {
        guard let coordinator, coordinator.rows.indices.contains(selectedRow) else { return }
        coordinator.onPlay(coordinator.rows[selectedRow], coordinator.rows)
    }
    @objc private func addToPlaylist(_ sender: NSMenuItem) {
        guard let coordinator, let playlist = sender.representedObject as? String else { return }
        let ids = selectedRowIndexes.compactMap { coordinator.rows.indices.contains($0) ? coordinator.rows[$0].id : nil }
        coordinator.onAddToPlaylist(ids, playlist)
    }
    @objc private func removeFromPlaylist() {
        guard let coordinator, let playlist = coordinator.currentPlaylistID else { return }
        let isSubscribed = coordinator.subscriptionPlaylistID != nil
        let ids = selectedRowIndexes.compactMap { row -> String? in
            guard coordinator.rows.indices.contains(row) else { return nil }
            // Use the per-position occurrence key on subscribed playlists so duplicate songs don't get bulk-deleted.
            return isSubscribed ? (coordinator.rows[row].subscriptionKey ?? coordinator.rows[row].id) : coordinator.rows[row].id
        }
        coordinator.onRemoveFromPlaylist(ids, playlist)
    }

    @objc private func playNext() { enqueueSelection(next: true) }
    @objc private func addToQueue() { enqueueSelection(next: false) }
    private func enqueueSelection(next: Bool) {
        guard let coordinator else { return }
        let selected = selectedRowIndexes.compactMap { coordinator.rows.indices.contains($0) ? coordinator.rows[$0] : nil }
        PlayerArtwork.folder = coordinator.artworkFolder
        PlaybackController.shared.enqueue(selected, next: next)
    }
    @objc private func revealSelection() {
        guard let coordinator else { return }
        let urls = selectedRowIndexes.compactMap { coordinator.rows.indices.contains($0) ? coordinator.rows[$0].path.map { URL(fileURLWithPath: $0) } : nil }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    @objc private func showTrackInfo() {
        guard let coordinator, coordinator.isActive else { return }
        let indices = selectedRowIndexes.filter { coordinator.rows.indices.contains($0) }.sorted()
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
        let spacing = table.intercellSpacing.width * CGFloat(max(0, shown.count - 1))
        let fixed = shown.filter { $0.spec.width >= 1 }.reduce(0) { $0 + $1.spec.width }
        let flexible = max(0, contentView.bounds.width - spacing - fixed - 20).rounded(.down)
        // The shares of the flexible columns left on screen, so they still fill the width.
        let shares = shown.filter { $0.spec.width < 1 }.reduce(0) { $0 + $1.spec.width }
        // Rounding each flexible column down separately leaves up to a few points over, which moved the
        // fixed columns behind them (Year, Time) at every width: the last flexible one takes the exact rest.
        let lastFlexible = shown.last { $0.spec.width < 1 }?.spec.id
        var used: CGFloat = 0
        for (column, spec) in shown {
            if spec.width >= 1 {
                column.width = spec.width
            } else if spec.id == lastFlexible {
                column.width = max(0, flexible - used)
            } else {
                let width = (flexible * spec.width / max(shares, 0.01)).rounded(.down)
                column.width = width
                used += width
            }
        }
    }
}
#endif
