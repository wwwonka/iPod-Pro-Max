import Foundation
import Testing
@testable import AppLogic

@Suite struct ArtistSongsTests {
    private func song(_ id: String, title: String = "Song", available: Bool = true) -> TrackRow {
        TrackRow(id: id, title: title, artist: "Artist", album: "Album", number: "1", year: "", duration: "1:00", path: available ? "/\(id)" : nil)
    }
    private func album(_ id: String, _ rows: [TrackRow]) -> AlbumInfo {
        AlbumInfo(id: id, title: id, year: "", rows: rows, durationMs: 60_000)
    }

    @Test func selectionSpansAlbumsWithoutHeadersAndSpacers() {
        var list = ArtistSongs()
        list.rebuild([album("a", [song("1")]), album("b", [song("2"), song("3", available: false)])], query: "") { _ in 64 }
        #expect(list.entries.count == 7)
        #expect(list.sections.map(\.headerRow) == [0, 3])
        #expect(list.sections.map(\.spacerRow) == [2, 6])
        #expect(list.selected(IndexSet(0..<8)).map(\.id) == ["1", "2", "3"])
        #expect(list.targets(at: 4, selected: IndexSet([1, 4, 5])).map(\.id) == ["1", "2", "3"])
        #expect(list.targets(at: 4, selected: IndexSet(integer: 1)).map(\.id) == ["2"])
        #expect(list.reselect(["1", "3", "missing"]) == IndexSet([1, 5]))
        #expect(list.albumIndex(at: 2) == 0 && list.albumIndex(at: 6) == 1)
        #expect(list.albumIndex(at: -1) == -1 && list.albumIndex(at: 7) == -1)
        #expect(list.songIndex(at: 4) == 0 && list.songIndex(at: 5) == 1)
        #expect(list.song(at: 0) == nil && list.song(at: 6) == nil && list.song(at: -1) == nil)
        #expect(list.summary == "2 ALBUMS, 3 SONGS")
    }

    @Test func searchReindexesRowsAndRestoresTheFullList() {
        let albums = [album("a", [song("1", title: "Été"), song("2", title: "Winter")]), album("b", [song("3", title: "Summer")])]
        var list = ArtistSongs()
        list.rebuild(albums, query: " ete ") { Double($0) }
        #expect(list.tracks.map(\.id) == ["1"])
        #expect(list.sections.count == 1 && list.sections[0].album.rows.count == 1)
        #expect(list.summary == "1 ALBUM, 1 SONG")
        list.rebuild(albums, query: "missing") { Double($0) }
        #expect(list.entries.isEmpty && list.tracks.isEmpty && list.sections.isEmpty)
        list.rebuild(albums, query: "") { Double($0) }
        #expect(list.tracks.map(\.id) == ["1", "2", "3"])
    }

    @Test func spacingChangesOnlyNotifyAffectedRows() {
        var list = ArtistSongs()
        list.rebuild([album("a", [song("1")]), album("b", [song("2"), song("3")])], query: "") { _ in 64 }
        let minorChange = list.updateSpacing(minimumChange: 0.5) { _ in 64.4 }
        #expect(minorChange.isEmpty)
        let expanded = list.updateSpacing(minimumChange: 0.5) { $0 == 1 ? 100 : 64 }
        #expect(expanded == IndexSet(integer: 2))
        #expect(list.tracks.map(\.id) == ["1", "2", "3"])
        let unchanged = list.updateSpacing(minimumChange: 0.5) { $0 == 1 ? 100 : 64 }
        #expect(unchanged.isEmpty)
    }

    @Test func albumDragPrefersAvailableFilesAndKeepsUnavailableAlbumsDraggable() {
        let missing = song("missing", available: false)
        #expect(ArtistSongs.dragIDs([missing, song("local")]) == ["local"])
        #expect(ArtistSongs.dragIDs([missing]) == ["missing"])
        #expect(ArtistSongs.dragIDs([]).isEmpty)
    }

    @Test func albumSummaryOmitsSubMinuteDurations() {
        #expect(ArtistSongs.albumSummary(1, durationMs: 59_999) == "1 SONG")
        #expect(ArtistSongs.albumSummary(2, durationMs: 3_900_000) == "2 SONGS, 1 HR 5 MIN")
    }

    @Test func mixedFavoritesBecomeFavoritesAndAnOutsideClickLeavesTheSelectionAlone() {
        var list = ArtistSongs()
        list.rebuild([album("a", [song("1"), song("2"), song("3")])], query: "") { _ in 64 }
        let selection = IndexSet([1, 2])
        let mixed = list.favoriteChange(at: 1, selected: selection) { $0.id == "1" }
        #expect(mixed?.ids == ["1", "2"] && mixed?.value == true)
        #expect(list.favoriteChange(at: 2, selected: selection) { _ in true }?.value == false)
        #expect(list.favoriteChange(at: 3, selected: selection) { _ in false }?.ids == ["3"])
        #expect(list.favoriteChange(at: 0, selected: selection) { _ in false } == nil)
    }

    @Test func menuOffersPlayOnlyForOneAvailableSong() {
        #expect(ArtistSongs.menu(for: [song("1")], playlists: []).map(\.title) == ["Play", "Play Next", "Add to Queue", "Reveal in Finder"])
        #expect(ArtistSongs.menu(for: [song("1"), song("2")], playlists: []).map(\.title) == ["Play Next", "Add to Queue", "Reveal in Finder"])
        #expect(ArtistSongs.menu(for: [song("1", available: false)], playlists: []).map(\.title) == ["Play Next", "Add to Queue"])
    }
}
