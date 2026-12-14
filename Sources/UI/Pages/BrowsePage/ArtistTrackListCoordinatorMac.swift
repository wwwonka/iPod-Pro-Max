#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import Foundation
import SwiftCrossUI

extension ArtistTrackList {
    @MainActor final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        enum Entry {
            case album(AlbumInfo)
            case song(TrackRow)
            case spacer(CGFloat)
        }
        struct AlbumSection {
            let album: AlbumInfo
            let headerRow: Int
            let spacerRow: Int
        }

        var artistID = ""
        var artistTitle = ""
        var artistTrackCount = 0
        var albums: [AlbumInfo] = []
        var showArtistInAlbumHeader = false
        var allowsPhotoSelection = false
        private var keysAlbums: [AlbumInfo] = []
        private var foldedSongKeys: [[String]] = []
        var artworkFolder: URL?
        var playlists: [PlaylistInfo] = []
        var entries: [Entry] = []
        var albumSections: [AlbumSection] = []
        private var entryAlbumIndex: [Int] = []
        private var entrySongIndexInAlbum: [Int] = []

        func albumIndex(atRow row: Int) -> Int {
            entryAlbumIndex.indices.contains(row) ? entryAlbumIndex[row] : -1
        }

        private func spacerHeight(for trackCount: Int, tableWidth: CGFloat) -> CGFloat {
            let rightHeight = ArtistLayoutMetrics.albumHeaderHeight + CGFloat(trackCount) * ArtistLayoutMetrics.songHeight
            let minPad = max(0, ArtistLayoutMetrics.minCoverBlockHeight(for: tableWidth) - rightHeight)
            return minPad + ArtistLayoutMetrics.albumSpacing
        }

        func updateSpacerHeights(forTableWidth width: CGFloat) -> IndexSet {
            var changed = IndexSet()
            for section in albumSections {
                let next = spacerHeight(for: section.album.rows.count, tableWidth: width)
                if entries.indices.contains(section.spacerRow), case .spacer(let current) = entries[section.spacerRow], abs(current - next) >= 0.5 {
                    entries[section.spacerRow] = .spacer(next)
                    changed.insert(section.spacerRow)
                }
            }
            return changed
        }

        func rebuildEntries(sameAlbums: Bool, tableWidth: CGFloat = 0) {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            var matchedAlbums: [AlbumInfo] = []
            if trimmed.isEmpty {
                matchedAlbums = albums
            } else {
                if !sameAlbums || !albums.sameStorage(as: keysAlbums) {
                    foldedSongKeys = albums.map { $0.rows.map(FastSearch.rowKey) }
                    keysAlbums = albums
                }
                let needle = FastSearch.fold(trimmed)
                for (albumIndex, album) in albums.enumerated() {
                    let keys = foldedSongKeys[albumIndex]
                    var matched: [TrackRow] = []
                    for (rowIndex, row) in album.rows.enumerated() where FastSearch.containsUTF8(keys[rowIndex], needle: needle) {
                        matched.append(row)
                    }
                    if !matched.isEmpty {
                        var copy = album
                        copy.rows = matched
                        matchedAlbums.append(copy)
                    }
                }
            }

            var nextEntries: [Entry] = []
            var nextSections: [AlbumSection] = []
            var nextAlbumIndex: [Int] = []
            var nextSongIndexInAlbum: [Int] = []

            for (secIdx, album) in matchedAlbums.enumerated() {
                let headerRow = nextEntries.count
                nextEntries.append(.album(album))
                nextAlbumIndex.append(secIdx)
                nextSongIndexInAlbum.append(-1)

                for (songIdx, song) in album.rows.enumerated() {
                    nextEntries.append(.song(song))
                    nextAlbumIndex.append(secIdx)
                    nextSongIndexInAlbum.append(songIdx)
                }

                let spacerRow = nextEntries.count
                nextSections.append(AlbumSection(album: album, headerRow: headerRow, spacerRow: spacerRow))
                nextEntries.append(.spacer(spacerHeight(for: album.rows.count, tableWidth: tableWidth)))
                nextAlbumIndex.append(secIdx)
                nextSongIndexInAlbum.append(-1)
            }

            entries = nextEntries
            albumSections = nextSections
            entryAlbumIndex = nextAlbumIndex
            entrySongIndexInAlbum = nextSongIndexInAlbum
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
        weak var table: NSTableView?

        func selectedSongIDs(_ table: NSTableView) -> [String] {
            table.selectedRowIndexes.compactMap { index in
                guard entries.indices.contains(index), case .song(let song) = entries[index] else { return nil }
                return song.id
            }
        }

        /// The clicked song, or the whole selection when it is part of it; a mixed selection
        /// becomes all favorites. The selection itself doesn't change.
        func toggleFavorite(row: Int) {
            guard let table, let onToggleFavorite, entries.indices.contains(row), case .song = entries[row] else { return }
            let songs = (table.selectedRowIndexes.contains(row) ? table.selectedRowIndexes : IndexSet(integer: row)).compactMap { index -> TrackRow? in
                guard entries.indices.contains(index), case .song(let song) = entries[index] else { return nil }
                return song
            }
            onToggleFavorite(songs.map(\.id), songs.contains { !ListAppearance.shared.isFavorite($0) })
        }

        func reloadVisibleSongs() {
            guard let table else { return }
            let visible = table.rows(in: table.visibleRect)
            for index in visible.location..<NSMaxRange(visible) where entries.indices.contains(index) {
                guard case .song(let song) = entries[index],
                      let cell = table.view(atColumn: 0, row: index, makeIfNecessary: false) as? ArtistSongCell else { continue }
                showFavorite(song, in: cell)
            }
        }

        private func showFavorite(_ song: TrackRow, in cell: ArtistSongCell) {
            cell.favorite.isHidden = onToggleFavorite == nil || song.path == nil
            guard !cell.favorite.isHidden else { return }
            cell.favorite.show(ListAppearance.shared.isFavorite(song)) { [weak self, weak cell] in
                guard let self, let cell, let table = self.table else { return }
                self.toggleFavorite(row: table.row(for: cell))
            }
        }

        @objc func playSelected(_ table: NSTableView) {
            guard entries.indices.contains(table.clickedRow), case .song(let row) = entries[table.clickedRow], row.path != nil else { return }
            if let event = NSApp.currentEvent, table.hitTest(table.superview?.convert(event.locationInWindow, from: nil) ?? .zero) is FavoriteButton { return }
            onPlay(row, entries.compactMap { if case .song(let song) = $0 { song } else { nil } })
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            syncSelectionCards()
        }

        func syncSelectionCards() {
            guard let table else { return }
            table.enumerateAvailableRowViews { view, row in
                guard let cell = view.view(atColumn: 0) as? ArtistSongCell else { return }
                let selected = table.selectedRowIndexes.contains(row)
                let joinsAbove = (row > 0 && table.selectedRowIndexes.contains(row - 1) && isSongRow(row - 1))
                let joinsBelow = (table.selectedRowIndexes.contains(row + 1) && isSongRow(row + 1))
                cell.selected = selected
                cell.contentCard.joinsAbove = joinsAbove
                cell.contentCard.joinsBelow = joinsBelow
            }
        }

        private func isSongRow(_ row: Int) -> Bool {
            guard entries.indices.contains(row), case .song = entries[row] else { return false }
            return true
        }

        private static let songRowID = NSUserInterfaceItemIdentifier("artistSongRow")
        private static let plainRowID = NSUserInterfaceItemIdentifier("artistPlainRow")
        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            guard entries.indices.contains(row), case .song = entries[row] else {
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
            case .spacer(let height): return max(1, height)
            }
        }

        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
            if case .song = entries[row] { return true }
            return false
        }

        func selectedIDs(_ table: NSTableView, row: Int) -> [String] {
            let indexes = table.selectedRowIndexes.contains(row) ? table.selectedRowIndexes : IndexSet(integer: row)
            return indexes.compactMap { index in
                guard entries.indices.contains(index), case .song(let song) = entries[index] else { return nil }
                return song.id
            }
        }

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            guard case .song = entries[row] else { return nil }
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
                        playTracksInOrder(album.rows, artworkFolder: self.artworkFolder, onPlay: self.onPlay)
                    },
                    onShuffle: { [weak self] in
                        guard let self else { return }
                        shuffleTracks(album.rows, artworkFolder: self.artworkFolder, onPlay: self.onPlay)
                    },
                    onEnqueue: { [weak self] in
                        guard let self else { return }
                        PlaybackController.shared.artworkFolder = self.artworkFolder
                        PlaybackController.shared.enqueue(album.rows, next: false)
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
                let songIdx = entrySongIndexInAlbum.indices.contains(row) ? max(0, entrySongIndexInAlbum[row]) : row
                cell.contentCard.isCard = songIdx % 2 == 0
                let selected = tableView.selectedRowIndexes.contains(row)
                cell.selected = selected
                cell.contentCard.joinsAbove = (row > 0 && tableView.selectedRowIndexes.contains(row - 1) && isSongRow(row - 1))
                cell.contentCard.joinsBelow = (tableView.selectedRowIndexes.contains(row + 1) && isSongRow(row + 1))
                cell.hovered = false
                let player = PlaybackController.shared
                cell.isCurrent = (player.track?.id == song.id)
                cell.isPlaying = player.playing && cell.isCurrent
                cell.show(song)
                cell.onMore = { [weak tableView, weak cell] button in
                    guard let queueTable = tableView as? ArtistQueueTable, let cell else { return }
                    let currentRow = queueTable.row(for: cell)
                    guard currentRow >= 0,
                          let c = queueTable.artistCoordinator,
                          c.entries.indices.contains(currentRow),
                          case .song(let target) = c.entries[currentRow] else { return }
                    let songs = queueTable.selectedRowIndexes.contains(currentRow) ? queueTable.selectedSongs() : [target]
                    queueTable.songMenu(songs: songs).popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY + 4), in: button)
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
