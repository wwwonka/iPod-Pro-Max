import Foundation
import LibraryKit
import Testing
@testable import AppLogic

@Suite struct TrackListSortTests {
    @Test func menuAndHeadersShareDirection() {
        var sort = TrackListSort()
        sort.apply(.trackColumn(2))
        #expect(sort.title("Title", column: 2) == "Title ↑")
        sort.clickHeader(2, inPlaylist: false)
        #expect(!sort.ascending)
        sort.apply(.ascending)
        #expect(sort.ascending)
        sort.choose(column: nil, ascending: false)
        #expect(sort == TrackListSort())
    }

    @Test func widthAllocationAndNeighborCompensation() {
        let layout = TrackColumnLayout([
            .init(id: "title", limits: 80 ... 2000, weight: 0.5),
            .init(id: "artist", limits: 60 ... 500, weight: 0.3),
            .init(id: "year", limits: 40 ... 100, weight: 0.2)
        ])
        let initial = layout.widths(available: 400, saved: [:])
        #expect(initial == [200, 120, 80])
        let dragged = layout.resizing(0, to: 225, widths: initial)
        #expect(dragged == [225, 95, 80])
        #expect(layout.resizing(0, to: 500, widths: initial) == [300, 60, 40])
        #expect(layout.resizing(2, to: 200, widths: initial) == [200, 100, 100])
        let saved = layout.proportions(dragged, preserving: [:])
        let hidden = TrackColumnLayout(Array(layout.columns.prefix(2)))
        let pair = hidden.widths(available: 400, saved: saved)
        #expect(pair.reduce(0, +) == 400)
        let changed = hidden.proportions([200, 200], preserving: saved)
        #expect(layout.widths(available: 400, saved: changed) == [160, 160, 80])
        for budget in [0, 101, 180, 233, 967, 2001] {
            let widths = layout.widths(available: Double(budget), saved: saved)
            #expect(widths.reduce(0, +) == Double(budget))
            if budget >= 180 {
                #expect(zip(layout.columns, widths).allSatisfy { $0.limits.contains($1) })
            }
        }
    }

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

    @Test func numbersSortByValueWithMissingOnesFirst() {
        var sort = TrackListSort(); sort.clickHeader(0, inPlaylist: false)
        let rows = [Row(id: "10", text: "10"), Row(id: "none", text: ""), Row(id: "2", text: "2"), Row(id: "also 2", text: "2")]
        func ids() -> [String] { sort.sorted(rows, kind: .number, text: \.text, number: { Int($0.text) ?? 0 }).map(\.id) }
        #expect(ids() == ["none", "2", "also 2", "10"])
        sort.clickHeader(0, inPlaylist: false)
        #expect(ids() == ["10", "2", "also 2", "none"])
    }

    @Test func optionalColumnsAreHiddenUntilShown() {
        let optional: Set = ["albumArtist", "genre", "composer", "discNumber", "rating",
                             "comment", "grouping", "bpm", "bitrate", "size", "kind", "dateModified"]
        #expect(TrackListColumns.optional == optional)
        for kind in TrackListKind.allCases {
            #expect(optional.isSubset(of: kind.defaultHiddenColumns))
            #expect(TrackListColumns.hiddenColumns(for: kind, overrides: [kind.rawValue: []]) == optional)
        }
        #expect(TrackListColumns.hiddenColumns(for: .playlist, overrides: ["playlist": ["year"]], shown: ["playlist": ["genre", "later"]])
            == optional.subtracting(["genre"]).union(["year"]))
        for kind in [TrackListKind.podcasts, .recentPodcasts, .ipod] {
            #expect(!kind.supportsOptionalColumns)
            #expect(TrackListColumns.availableOptional(for: kind).isEmpty)
            #expect(TrackListColumns.hiddenColumns(for: kind, overrides: [:], shown: [kind.rawValue: ["genre", "bpm"]]) == kind.defaultHiddenColumns,
                    "A saved choice can't show an optional column in a list that can't fill it")
            #expect(!TrackListColumns.isAvailable("genre", for: kind) && TrackListColumns.isAvailable("artist", for: kind))
        }
        for kind in [TrackListKind.allSongs, .videos, .audiobooks, .tvShows] {
            #expect(kind.supportsOptionalColumns && TrackListColumns.availableOptional(for: kind) == optional)
            #expect(TrackListColumns.isAvailable("comment", for: kind))
        }
    }

    @Test func optionalColumnsShowOnlyWhatTheLibraryKnows() throws {
        let modified = Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 14, hour: 12))!
        var full = LibraryTrack(path: "/a.flac", title: "A", fileExtension: "flac")
        full.albumArtist = "Band"; full.genre = "Rock"; full.composer = "Writer"; full.discNumber = 2; full.rating = 3
        full.comment = "Note"; full.grouping = "Group"; full.bpm = 120; full.bitrate = 320
        full.fileSize = 2_000_000; full.isLossless = true; full.dateModified = modified
        var video = full
        video.id = UUID(); video.kind = .video
        let bare = LibraryTrack(path: "/b.mp3", title: "B", artist: "Solo", fileExtension: "mp3")
        let library = Library.portable(PortableLibraryCache(tracks: [full, bare, video]), source: "test")
        func values(_ row: TrackRow) -> [String] { trackColumns.filter(\.optional).map { row[keyPath: $0.value] } }
        let size = ByteCountFormatter.string(fromByteCount: 2_000_000, countStyle: .file)
        let expected = ["Band", "Rock", "Writer", "2", "★★★", "Note", "Group", "120", "320 kbps", size, "FLAC (Lossless)", "2026-03-14"]
        #expect(values(try #require(library.allRows.first { $0.title == "A" })) == expected)
        #expect(values(try #require(library.videoRows.first)) == expected)
        #expect(values(try #require(library.allRows.first { $0.title == "B" }))
            == ["", "", "", "", "", "", "", "", "", "", "MP3", ""],
            "Artist never stands in for a missing Album Artist; an extension alone still names the kind")
        let missing = TrackRow(id: "missing", title: "Missing", artist: "", album: "", number: "", year: "", duration: "")
        #expect(trackColumns.filter(\.optional).allSatisfy { missing[keyPath: $0.value].isEmpty })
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
        #expect(legacyAllSongs == ["album", "albumArtist", "genre", "composer", "discNumber", "rating",
                                   "comment", "grouping", "bpm", "bitrate", "size", "kind", "dateModified"])
    }

    @Test func columnOrderIsNormalizedBetweenFixedEdges() {
        let defaults = trackColumns.map(\.id)
        #expect(TrackListColumns.order(saved: nil) == defaults)
        #expect(TrackListColumns.order(saved: []) == defaults)
        #expect(TrackListColumns.order(saved: ["favorite", "year", "title", "year", "mystery", "sync", "artist"])
            == ["sync", "number", "year", "time", "dateAdded", "albumArtist", "genre", "composer", "discNumber", "rating",
                "comment", "grouping", "bpm", "bitrate", "size", "kind", "dateModified", "title", "artist", "album", "status", "favorite"],
            "Duplicates go, fixed columns return to the edges, missing ones sit beside their default neighbor")
    }

    @Test func insertingStaysInsideTheEdgesAndKeepsUnknownColumns() {
        let saved = ["number", "title", "mystery", "artist", "album", "year", "time", "dateAdded", "albumArtist", "genre", "composer", "discNumber", "rating", "comment", "grouping", "bpm", "bitrate", "size", "kind", "dateModified"]
        func insert(_ id: String, _ anchor: String?) -> [String]? {
            TrackListColumns.order(saved: saved, inserting: id, before: anchor)
        }
        #expect(insert("year", "artist") == ["number", "title", "mystery", "year", "artist", "album", "time", "dateAdded", "albumArtist", "genre", "composer", "discNumber", "rating", "comment", "grouping", "bpm", "bitrate", "size", "kind", "dateModified"])
        #expect(insert("year", "sync")?.first == "year")
        #expect(insert("year", "favorite")?.last == "year")
        #expect(insert("year", nil)?.last == "year")
        #expect(insert("year", "year") == saved)
        #expect(insert("favorite", "title") == nil)
        #expect(insert("year", "nowhere") == nil)
    }

    @Test func aDraggedColumnPassesItsNeighborsAtTheirCenters() throws {
        let slots: [TrackColumnDrag.Slot] = [.init(id: "title", minX: 20, width: 200), .init(id: "artist", minX: 220, width: 100),
                                             .init(id: "year", minX: 320, width: 50)]
        #expect(TrackColumnDrag("sync", in: slots) == nil)
        var drag = try #require(TrackColumnDrag("artist", in: slots))
        drag.move(by: 25)
        #expect(drag.target == 1 && drag.landing == .unchanged && drag.offsets["year"] == 0)
        drag.move(by: 26)
        #expect(drag.landing == .before(nil) && drag.offsets == ["title": 0, "artist": 26, "year": -100])
        drag.move(by: 900)
        #expect(drag.offset == 50, "Never over the fixed columns")
        drag.move(by: -100)
        #expect(drag.target == 1)
        drag.move(by: -900)
        #expect(drag.offset == -200 && drag.landing == .before("title") && drag.leading == "artist")
        #expect(drag.offsets["title"] == 100)

        var first = try #require(TrackColumnDrag("title", in: slots))
        first.move(by: 51)
        #expect(first.landing == .before("year") && first.leading == "artist" && first.offsets["year"] == 0)
    }
}
