#if canImport(AppKitBackend)
import AppKit
import AppLogic
import Foundation

extension GroupList {
    /// The group list: Track Info edits every song of the selected groups.
    final class GroupTable: NSTableView {
        let imageDrop = ImageDropRouter()
        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            imageDrop.update(sender, in: self) ?? super.draggingEntered(sender)
        }
        override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
            imageDrop.update(sender, in: self) ?? super.draggingUpdated(sender)
        }
        override func draggingExited(_ sender: NSDraggingInfo?) { imageDrop.clear(); super.draggingExited(sender) }
        override func draggingEnded(_ sender: NSDraggingInfo) { imageDrop.clear(); super.draggingEnded(sender) }
        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            imageDrop.perform(sender) || super.performDragOperation(sender)
        }

        override var isOpaque: Bool { false }
        override func drawBackground(inClipRect clipRect: NSRect) {}
        weak var coordinator: Coordinator?

        func selectedSongs() -> [TrackRow] {
            coordinator?.tracks(for: selectedRowIndexes) ?? []
        }
        override func becomeFirstResponder() -> Bool {
            TrackInfoCommand.register { [weak self] in self?.selectedSongs() ?? [] }
            return super.becomeFirstResponder()
        }
        override func keyDown(with event: NSEvent) {
            if PageFocusMemory.keyCode(event, is: 123), selectedColumn == 0 {
                PageFocusMemory.leaveContentLeft(event, in: window, atLeftEdge: true)
                return
            }
            if TrackInfoCommand.handle(event, selectedSongs) { return }
            super.keyDown(with: event)
        }
        override func menu(for event: NSEvent) -> NSMenu? {
            guard let coordinator else { return nil }
            let row = self.row(at: convert(event.locationInWindow, from: nil))
            guard row >= 0 else { return nil }
            if !selectedRowIndexes.contains(row) { selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) }
            let tracks = selectedSongs()
            var single: NamedGroup?
            if selectedRowIndexes.count == 1, let selected = selectedRowIndexes.first, coordinator.groups.indices.contains(selected) {
                single = coordinator.groups[selected]
            }
            let title = single.map { $0.displayName ?? $0.id }
            let photoGroup = (coordinator.onChoosePhoto != nil && single?.isAllEntry == false) ? single?.id : nil
            return rowMenu.make(
                songs: tracks,
                playlists: SongMenu.playlistChoices(coordinator.playlists),
                artworkFolder: coordinator.artworkFolder,
                context: .artistSelection(title: title, canChoosePhoto: photoGroup != nil),
                actions: .init(
                    shuffle: { [weak self] rows in
                        guard let c = self?.coordinator else { return }
                        shuffleTracks(rows, onPlay: c.onPlay)
                    },
                    addToPlaylist: { [weak self] ids, id in
                        self?.coordinator?.onAddToPlaylist(ids, id)
                    },
                    choosePhoto: { [weak self] in
                        if let photoGroup { self?.coordinator?.onChoosePhoto?(photoGroup) }
                    }
                )
            )
        }
        private let rowMenu = SongRowMenu()
    }

    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var sectionIcon: String?
        var favoriteIcon: FavoriteIcon = .heart
        var showsSyncCheckboxes = false
        var groups: [NamedGroup] = []
        var tracksByGroup: [String: [TrackRow]] = [:]
        var artworkFolder: URL?
        var onPlay: (TrackRow, [TrackRow]) -> Void = { _, _ in }
        var playlists: [PlaylistInfo] = []
        var onAddToPlaylist: ([String], String) -> Void = { _, _ in }
        var onChoosePhoto: ((String) -> Void)?
        var onSelect: (Set<String>) -> Void = { _ in }
        var isSyncing = false
        var lastSelectedIDs: Set<String> = []
        private var dragPayload: String?

        func tracks(for rowIndices: IndexSet) -> [TrackRow] {
            let selectedGroups = rowIndices.compactMap { row -> [TrackRow]? in
                guard groups.indices.contains(row) else { return nil }
                let group = groups[row]
                if group.isAllEntry {
                    return groups.filter { !$0.isAllEntry }.flatMap { tracksByGroup[$0.id] ?? [] }
                }
                return tracksByGroup[group.id]
            }
            return TrackInfoSelection.songs(selectedGroups)
        }

        @MainActor @objc func doubleClickedRow(_ sender: NSTableView) {
            let row = sender.clickedRow
            guard row >= 0 else { return }
            let rows = tracks(for: IndexSet(integer: row))
            playTracksInOrder(rows, onPlay: onPlay)
        }
        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            guard groups.indices.contains(row), !groups[row].isAllEntry else { return nil }
            if dragPayload == nil {
                let indexes = tableView.selectedRowIndexes.contains(row) ? tableView.selectedRowIndexes : IndexSet(integer: row)
                let ids = indexes.flatMap { index in
                    guard groups.indices.contains(index), !groups[index].isAllEntry else { return [TrackRow]() }
                    return tracksByGroup[groups[index].id] ?? []
                }.map(\.id)
                dragPayload = TrackDrag.begin(ids)
            }
            guard let dragPayload else { return nil }
            let item = NSPasteboardItem()
            item.setString(dragPayload, forType: .string)
            return item
        }
        func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            dragPayload = nil
            TrackDrag.end()
        }

        private static let rowViewID = NSUserInterfaceItemIdentifier("groupRow")
        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            let rowView = (tableView.makeView(withIdentifier: Self.rowViewID, owner: nil) as? RoundedTrackRowView) ?? {
                let v = RoundedTrackRowView()
                v.identifier = Self.rowViewID
                return v
            }()
            rowView.fillsFullRow = true
            return rowView
        }

        func numberOfRows(in tableView: NSTableView) -> Int { groups.count }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            let id = NSUserInterfaceItemIdentifier("groupCell")
            let cell = tableView.makeView(withIdentifier: id, owner: nil) as? GroupCell ?? GroupCell(id: id)
            cell.showGroup(groups[row], sectionIcon: sectionIcon, favoriteIcon: favoriteIcon)
            let group = groups[row]
            cell.avatar.onImageDrop = (onChoosePhoto == nil || group.isAllEntry) ? nil : { [weak cell] file in
                ImageDrop.setArtistPhoto(file, artist: group.id) { image in
                    guard let cell, cell.showsGroup(group.id) else { return }
                    cell.avatar.showPhoto(image, fade: true)
                }
            }
            cell.separatorHidden = Self.separatorHidden(row, in: tableView)
            return cell
        }

        /// A row's rule is its lower edge: a selected row covers it, and the one above it.
        static func separatorHidden(_ row: Int, in table: NSTableView) -> Bool {
            let selected = table.selectedRowIndexes
            return selected.contains(row) || selected.contains(row + 1)
        }
        static func updateSeparators(in table: NSTableView) {
            table.enumerateAvailableRowViews { rowView, row in
                (rowView.view(atColumn: 0) as? GroupCell)?.separatorHidden = separatorHidden(row, in: table)
            }
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            if let table = notification.object as? NSTableView { Self.updateSeparators(in: table) }
            guard !isSyncing, let table = notification.object as? NSTableView else { return }
            var rows = table.selectedRowIndexes
            if rows.count > 1, groups.first?.isAllEntry == true, rows.contains(0) {
                isSyncing = true
                if lastSelectedIDs.contains(NamedGroup.allArtistsID) {
                    rows.remove(0)
                } else {
                    rows = IndexSet(integer: 0)
                }
                table.selectRowIndexes(rows, byExtendingSelection: false)
                isSyncing = false
            }
            let next = Set(rows.compactMap { groups.indices.contains($0) ? groups[$0].id : nil })
            lastSelectedIDs = next
            onSelect(next)
        }
    }
}
#endif
