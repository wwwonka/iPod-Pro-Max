#if os(macOS)
import AppKit
import AppLogic
import Testing
@testable import AppUI

@MainActor
@Suite struct TrackColumnTests {
    private let song = TrackRow(id: UUID().uuidString, title: "Song", artist: "Artist", album: "Album",
                                number: "1", year: "2026", duration: "3:00", path: "/fixture/song.mp3")

    @Test func edgesAndHeader() throws {
        let table = MusicTrackTable()
        let coordinator = TrackTable.Coordinator()
        coordinator.table = table
        coordinator.showsFavorites = true
        coordinator.rows = [song]
        for index in trackColumns.indices {
            table.addTableColumn(NSTableColumn(identifier: .init(String(index))))
        }
        coordinator.applyColumns()
        let shown = table.tableColumns.filter { !$0.isHidden }
        #expect(shown.first === table.tableColumns[0])
        #expect(shown.last === table.tableColumns[trackColumns.count - 1])
        #expect(trackColumns[syncColumn].width == trackColumns[favoriteColumn].width)
        #expect(trackColumns[favoriteColumn].width < 18)
        #expect(!coordinator.tableView(table, shouldReorderColumn: titleColumn, toColumn: syncColumn))
        #expect(!coordinator.tableView(table, shouldReorderColumn: titleColumn, toColumn: favoriteColumn))
        #expect(coordinator.tableView(table, shouldReorderColumn: titleColumn, toColumn: 3))
        let sync = try #require(coordinator.tableView(table, viewFor: shown.first, row: 0) as? SyncTrackCell)
        #expect(!sync.checkbox.isHidden && sync.checkbox.isEnabled)
        let title = NSRect(x: 22, y: 0, width: 200, height: 24)
        let first = shown.first === table.tableColumns[titleColumn]
        #expect(TranslucentHeaderView.divider(in: title, firstVisible: first)?.minX == title.minX)
        #expect(TranslucentHeaderView.divider(in: title, firstVisible: true) == nil)
        let colors = FadedRule.colors(dark: false)
        #expect(colors.first?.alphaComponent == 0 && colors.last?.alphaComponent == 0)
        #expect(colors[1].alphaComponent > 0)
    }

    @Test func tableFavoriteFollowsRowAndReuse() throws {
        let table = MusicTrackTable()
        let coordinator = TrackTable.Coordinator()
        coordinator.showsFavorites = true
        coordinator.rows = [song]
        let column = NSTableColumn(identifier: .init(String(favoriteColumn)))
        let cell = try #require(coordinator.tableView(table, viewFor: column, row: 0) as? FavoriteTrackCell)
        let row = RoundedTrackRowView()
        row.addSubview(cell)
        #expect(cell.favorite.isHidden)
        row.isHovered = true
        #expect(!cell.favorite.isHidden)
        row.isSelected = true
        row.isHovered = false
        #expect(!cell.favorite.isHidden)
        row.isSelected = false
        #expect(cell.favorite.isHidden)
        cell.favorite.show(true) {}
        #expect(!cell.favorite.isHidden)
        cell.favorite.clear()
        row.isHovered = true
        #expect(cell.favorite.isHidden)
    }

    @Test func collectionFavorites() {
        let artist = ArtistSongCell()
        artist.favorite.show(false) {}
        #expect(artist.favorite.isHidden)
        artist.hovered = true
        #expect(!artist.favorite.isHidden)
        artist.hovered = false
        artist.selected = true
        #expect(!artist.favorite.isHidden)
        artist.selected = false
        artist.favorite.show(true) {}
        #expect(!artist.favorite.isHidden)
        for playlist in [false, true] {
            let cell = SongCell(frame: NSRect(x: 0, y: 0, width: 800, height: 44))
            cell.playlistMode = playlist
            cell.show(song, favorite: false)
            cell.layoutSubtreeIfNeeded()
            #expect(cell.favorite.frame.midX < cell.lead.frame.midX)
            #expect(cell.favorite.isHidden)
            cell.hovered = true
            #expect(!cell.favorite.isHidden)
            cell.hovered = false
            cell.selected = true
            #expect(!cell.favorite.isHidden)
            cell.selected = false
            #expect(cell.favorite.isHidden)
            cell.show(song, favorite: true)
            #expect(!cell.favorite.isHidden)
        }
    }

    @Test func collectionDownloadButton() throws {
        let header = AlbumPageHeaderView()
        header.refreshDownload(.offered)
        let button = try #require(header.subviews.compactMap { $0 as? CircleButton }.first {
            $0.subviews.contains { $0 is DownloadGlyph }
        })
        #expect(!button.isHidden && button.isEnabled)
        button.fill = .systemPink
        header.refreshDownload(.downloaded)
        #expect(!button.isHidden && !button.isEnabled)
        #expect(button.toolTip == "Downloaded")
        button.updateLayer()
        #expect(button.layer?.shadowOpacity == 0)
        #expect((button.layer?.backgroundColor?.alpha ?? 1) < 0.1)
        let glyph = try #require(button.subviews.compactMap { $0 as? DownloadGlyph }.first)
        #expect(!glyph.isOnColor)
        button.highlight(true)
        #expect(button.layer?.animation(forKey: "press") == nil)
        header.refreshDownload(nil)
        #expect(button.isHidden)
        header.refreshDownload(.offered)
        #expect(button.isEnabled)
        button.updateLayer()
        #expect(glyph.isOnColor)
        #expect(button.layer?.backgroundColor?.alpha == 1)
    }
}
#endif
