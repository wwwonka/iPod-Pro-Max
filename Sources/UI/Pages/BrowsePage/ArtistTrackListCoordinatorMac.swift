#if canImport(AppKitBackend)
import AppKit
import AppLogic
import MacTheme

extension ArtistTrackList {
    @MainActor final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var songs = ArtistSongs()

        var artistID = ""
        var artistTitle = ""
        var artistTrackCount = 0
        var albums: [AlbumInfo] = []
        var showArtistInAlbumHeader = false
        var allowsPhotoSelection = false
        var artworkFolder: URL?
        var playlists: [PlaylistInfo] = []
        var entries: [ArtistSongs.Entry] { songs.entries }
        var albumSections: [ArtistSongs.Section] { songs.sections }

        func albumIndex(atRow row: Int) -> Int { songs.albumIndex(at: row) }

        func updateSpacerHeights(forTableWidth width: CGFloat) -> IndexSet {
            songs.updateSpacing(minimumChange: ArtistLayoutMetrics.changeThreshold) { Double(ArtistLayoutMetrics.spacerHeight(for: $0, tableWidth: width)) }
        }

        func rebuildEntries(tableWidth: CGFloat = 0) {
            songs.rebuild(albums, query: query) { Double(ArtistLayoutMetrics.spacerHeight(for: $0, tableWidth: tableWidth)) }
        }

        var dragPayload: String?
        var query = ""
        var devices: [String] = []
        var busyDevices: Set<String> = []
        var onSend: ([String], String) -> Void = { _, _ in }
        var onAddToPlaylist: ([String], String) -> Void = { _, _ in }
        var onChoosePhoto: () -> Void = {}
        var onPlay: (TrackRow, [TrackRow]) -> Void = { _, _ in }
        var onToggleFavorite: (([String], Bool) -> Void)?
        var isFavorite: (TrackRow) -> Bool = { _ in false }
        var onEnqueue: ([TrackRow], URL?) -> Void = { _, _ in }
        var playbackState: () -> (trackID: String?, playing: Bool) = { (nil, false) }
        var onTogglePlayback: ([TrackRow]) -> Bool = { _ in false }
        var coverRows: (AlbumInfo) -> [TrackRow] = \.rows
        weak var table: NSTableView?

        func selectedSongIDs(_ table: NSTableView) -> [String] {
            songs.selected(table.selectedRowIndexes).map(\.id)
        }

        /// The clicked song, or the whole selection when it is part of it; a mixed selection
        /// becomes all favorites. The selection itself doesn't change.
        func toggleFavorite(row: Int) {
            guard let table, let onToggleFavorite else { return }
            guard let change = songs.favoriteChange(at: row, selected: table.selectedRowIndexes,
                                                    isFavorite: isFavorite) else { return }
            onToggleFavorite(change.ids, change.value)
        }

        func reloadVisibleSongs() {
            guard let table else { return }
            let visible = table.rows(in: table.visibleRect)
            for index in visible.location..<NSMaxRange(visible) {
                guard let song = songs.song(at: index),
                      let cell = table.view(atColumn: 0, row: index, makeIfNecessary: false) as? ArtistSongCell else { continue }
                showFavorite(song, in: cell)
            }
        }

        private func showFavorite(_ song: TrackRow, in cell: ArtistSongCell) {
            guard onToggleFavorite != nil, song.path != nil else { cell.favorite.clear(); return }
            cell.favorite.show(isFavorite(song)) { [weak self, weak cell] in
                guard let self, let cell, let table = self.table else { return }
                self.toggleFavorite(row: table.row(for: cell))
            }
        }

        @objc func playSelected(_ table: NSTableView) {
            guard let row = songs.song(at: table.clickedRow), row.path != nil else { return }
            if let event = NSApp.currentEvent, table.hitTest(table.superview?.convert(event.locationInWindow, from: nil) ?? .zero) is FavoriteButton { return }
            onPlay(row, songs.tracks)
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            syncSelectionCards()
        }

        func syncSelectionCards() {
            guard let table else { return }
            table.enumerateAvailableRowViews { view, row in
                guard let cell = view.view(atColumn: 0) as? ArtistSongCell else { return }
                applySelection(cell, at: row, in: table)
            }
        }

        private func applySelection(_ cell: ArtistSongCell, at row: Int, in table: NSTableView) {
            let selected = table.selectedRowIndexes.contains(row)
            cell.selected = selected
            cell.contentCard.joinsAbove = row > 0 && table.selectedRowIndexes.contains(row - 1) && songs.song(at: row - 1) != nil
            cell.contentCard.joinsBelow = table.selectedRowIndexes.contains(row + 1) && songs.song(at: row + 1) != nil
        }

        private static let songRowID = NSUserInterfaceItemIdentifier("artistSongRow")
        private static let plainRowID = NSUserInterfaceItemIdentifier("artistPlainRow")
        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            guard songs.song(at: row) != nil else {
                return (tableView.makeView(withIdentifier: Self.plainRowID, owner: nil) as? PlainArtistRowView) ?? {
                    let v = PlainArtistRowView()
                    v.identifier = Self.plainRowID
                    return v
                }()
            }
            return (tableView.makeView(withIdentifier: Self.songRowID, owner: nil) as? ArtistSongRowView) ?? {
                let v = ArtistSongRowView()
                v.identifier = Self.songRowID
                return v
            }()
        }

        func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

        func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
            switch entries[row] {
            case .album: return ArtistLayoutMetrics.albumHeaderHeight
            case .song: return ArtistLayoutMetrics.songHeight
            case .spacer(let height): return max(1, CGFloat(height))
            }
        }

        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
            songs.song(at: row) != nil
        }

        func selectedIDs(_ table: NSTableView, row: Int) -> [String] {
            songs.targets(at: row, selected: table.selectedRowIndexes).map(\.id)
        }

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            guard songs.song(at: row) != nil else { return nil }
            if dragPayload == nil { dragPayload = TrackDrag.begin(selectedIDs(tableView, row: row)) }
            guard let dragPayload else { return nil }
            let item = NSPasteboardItem()
            item.setString(dragPayload, forType: .string)
            return item
        }

        func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession,
                       endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            dragPayload = nil
            TrackDrag.end()
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            switch entries[row] {
            case .album(let album):
                let id = NSUserInterfaceItemIdentifier("albumHeader")
                let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? AlbumHeaderCell) ?? AlbumHeaderCell()
                cell.identifier = id
                cell.configure(
                    album: album,
                    showArtist: showArtistInAlbumHeader,
                    devices: devices,
                    busy: busyDevices,
                    onPlay: { [weak self] in
                        guard let self else { return }
                        playTracksInOrder(album.rows, onPlay: self.onPlay)
                    },
                    onShuffle: { [weak self] in
                        guard let self else { return }
                        shuffleTracks(album.rows, onPlay: self.onPlay)
                    },
                    onEnqueue: { [weak self] in
                        guard let self else { return }
                        self.onEnqueue(album.rows, self.artworkFolder)
                    },
                    onSend: { [weak self] device in
                        self?.onSend(album.rows.map(\.id), device)
                    }
                )
                return cell
            case .song(let song):
                let id = NSUserInterfaceItemIdentifier("song")
                let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? ArtistSongCell) ?? ArtistSongCell()
                cell.identifier = id
                cell.contentCard.isCard = songs.songIndex(at: row) % 2 == 0
                applySelection(cell, at: row, in: tableView)
                cell.hovered = false
                let (currentTrackID, isPlaying) = playbackState()
                cell.lead.isCurrent = currentTrackID != nil && currentTrackID == song.id
                cell.lead.isPlaying = isPlaying && cell.lead.isCurrent
                cell.show(song)
                cell.onMore = { [weak tableView, weak cell] button in
                    guard let queueTable = tableView as? ArtistQueueTable, let cell else { return }
                    let currentRow = queueTable.row(for: cell)
                    guard currentRow >= 0,
                          let c = queueTable.artistCoordinator,
                          let target = c.songs.song(at: currentRow) else { return }
                    let songs = queueTable.selectedRowIndexes.contains(currentRow) ? queueTable.selectedSongs() : [target]
                    queueTable.songMenu(songs: songs).popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY + ArtistLayoutMetrics.menuGap), in: button)
                }
                showFavorite(song, in: cell)
                return cell
            case .spacer:
                let id = NSUserInterfaceItemIdentifier("spacer")
                return tableView.makeView(withIdentifier: id, owner: nil) ?? {
                    let v = NSView(); v.identifier = id; return v
                }()
            }
        }

        func tableView(_ tableView: NSTableView, didAdd rowView: NSTableRowView, forRow row: Int) {
            if let cell = rowView.view(atColumn: 0) as? ArtistSongCell {
                cell.contentCard.layer?.removeAnimation(forKey: "scrollReveal")
                cell.contentCard.text.layer?.removeAnimation(forKey: "scrollRevealText")
                cell.selected = rowView.isSelected
                cell.contentCard.emphasized = rowView.isEmphasized
                cell.refreshEmphasis()
            } else if let header = rowView.view(atColumn: 0) as? AlbumHeaderCell {
                header.clearScrollReveal()
            }
            (tableView as? ArtistQueueTable)?.scheduleVisibleReveal()
        }
    }
}
#endif
