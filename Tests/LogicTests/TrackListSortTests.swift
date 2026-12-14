import Foundation
import Testing
@testable import AppLogic
import iPodKit

@Suite struct TrackListSortTests {
    struct Row: Equatable { var id: String; var text: String; var date: Date? = nil }

    @Test func headerClicksCycleAndPlaylistsReturnToTheirOrder() {
        var sort = TrackListSort()
        sort.clickHeader(2, inPlaylist: true)
        #expect(sort.column == 2 && sort.ascending)
        sort.clickHeader(2, inPlaylist: true)
        #expect(sort.column == 2 && !sort.ascending)
        sort.clickHeader(2, inPlaylist: true)
        #expect(!sort.isSorted, "A playlist's third click restores its own order")
        sort.clickHeader(2, inPlaylist: false); sort.clickHeader(2, inPlaylist: false); sort.clickHeader(2, inPlaylist: false)
        #expect(sort.column == 2 && sort.ascending, "Elsewhere it cycles")
        sort.clickHeader(1, inPlaylist: false)
        #expect(sort.column == 1 && sort.ascending)
        #expect(sort.title("Name", column: 1) == "Name ↑" && sort.title("Time", column: 3) == "Time")
    }

    @Test func durationsCompareAsTimes() {
        var sort = TrackListSort(); sort.clickHeader(0, inPlaylist: false)
        let rows = [Row(id: "a", text: "10:00"), Row(id: "b", text: "1:05:00"), Row(id: "c", text: "9:59")]
        #expect(sort.sorted(rows, kind: .duration, text: \.text).map(\.id) == ["c", "a", "b"])
    }

    @Test func textIsFinderOrderAndEqualValuesKeepListOrder() {
        var sort = TrackListSort(); sort.clickHeader(0, inPlaylist: false)
        let rows = [Row(id: "1", text: "Track 10"), Row(id: "2", text: "Track 2"), Row(id: "3", text: "Track 2")]
        #expect(sort.sorted(rows, kind: .text, text: \.text).map(\.id) == ["2", "3", "1"])
        sort.clickHeader(0, inPlaylist: false)
        #expect(sort.sorted(rows, kind: .text, text: \.text).map(\.id) == ["1", "2", "3"], "Descending is stable too")
    }

    @Test func missingDatesSortFirst() {
        var sort = TrackListSort(); sort.clickHeader(0, inPlaylist: false)
        let rows = [Row(id: "new", text: "", date: Date(timeIntervalSince1970: 2)), Row(id: "none", text: ""), Row(id: "old", text: "", date: Date(timeIntervalSince1970: 1))]
        #expect(sort.sorted(rows, kind: .date, text: \.text, date: \.date).map(\.id) == ["none", "old", "new"])
    }

    @Test func unsortedKeepsRowsAndSelectionFollowsIDs() {
        let rows = [Row(id: "a", text: "b"), Row(id: "b", text: "a")]
        #expect(TrackListSort().sorted(rows, kind: .text, text: \.text) == rows)
        #expect(TrackListSort.reselect(["b"], in: rows, id: \.id) == [1])
        #expect(TrackListSort.reselect([], in: rows, id: \.id).isEmpty)
    }

    @Test func perListColumnDefaultsAndOverrides() {
        #expect(!TrackListKind.recentMusic.defaultHiddenColumns.contains("dateAdded"), "Recently Added shows Date Added")
        #expect(TrackListKind.recentMusic.defaultHiddenColumns.contains("number"), "Recently Added hides track number")
        #expect(TrackListKind.allSongs.defaultHiddenColumns.contains("dateAdded"), "All Songs hides Date Added by default")
        #expect(!TrackListKind.playlist.defaultHiddenColumns.contains("number"), "Playlists show #")
        #expect(TrackListKind.podcasts.defaultHiddenColumns.contains("album"), "Single podcast show hides redundant Album/Show")
        #expect(!TrackListKind.recentPodcasts.defaultHiddenColumns.contains("album"), "Recently Updated podcasts shows Show")

        let resolved = TrackListColumns.hiddenColumns(
            for: .recentMusic,
            overrides: ["recentMusic": ["title", "year"]],
            legacyHidden: ["artist"]
        )
        #expect(!resolved.contains("title"), "Title can never be hidden")
        #expect(resolved.contains("year"))
        #expect(!resolved.contains("artist"), "Legacy all-songs override does not leak into Recently Added")

        let legacyAllSongs = TrackListColumns.hiddenColumns(
            for: .allSongs,
            overrides: [:],
            legacyHidden: ["album"]
        )
        #expect(legacyAllSongs == ["album"])
    }
}
