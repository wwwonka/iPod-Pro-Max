@testable import AppLogic
import XCTest

final class AlbumBrowserOptionsTests: XCTestCase {
    private func makeAlbum(
        id: String,
        title: String,
        artist: String = "Artist",
        genre: String? = "Rock",
        year: String = "2020",
        rating: Int = 0,
        favoriteTrack: Bool = false
    ) -> AlbumInfo {
        let row = TrackRow(
            id: id + "-t1", title: "Song", artist: artist, album: title,
            number: "1", year: year, duration: "3:00", isFavorite: favoriteTrack
        )
        return AlbumInfo(
            id: id, title: title, year: year, genre: genre,
            rows: [row], durationMs: 180_000, rating: rating, artist: artist
        )
    }

    func testSortsByAllKeysAscendingAndDescending() {
        let a = makeAlbum(id: "a", title: "Alpha", artist: "Zed", genre: "Jazz", year: "2022", rating: 2)
        let b = makeAlbum(id: "b", title: "Beta", artist: "Amy", genre: "Ambient", year: "1998", rating: 5)
        let c = makeAlbum(id: "c", title: "Gamma", artist: "Mid", genre: "Rock", year: "2010", rating: 4)
        let albums = [c, a, b]

        XCTAssertEqual(
            AlbumBrowserOptions(primary: .title, secondary: nil, direction: .ascending).arranging(albums).map(\.id),
            ["a", "b", "c"]
        )
        XCTAssertEqual(
            AlbumBrowserOptions(primary: .title, secondary: nil, direction: .descending).arranging(albums).map(\.id),
            ["c", "b", "a"]
        )
        XCTAssertEqual(
            AlbumBrowserOptions(primary: .artist, secondary: nil, direction: .ascending).arranging(albums).map(\.id),
            ["b", "c", "a"]
        )
        XCTAssertEqual(
            AlbumBrowserOptions(primary: .genre, secondary: nil, direction: .ascending).arranging(albums).map(\.id),
            ["b", "a", "c"]
        )
        XCTAssertEqual(
            AlbumBrowserOptions(primary: .year, secondary: nil, direction: .ascending).arranging(albums).map(\.id),
            ["b", "c", "a"]
        )
        XCTAssertEqual(
            AlbumBrowserOptions(primary: .year, secondary: nil, direction: .descending).arranging(albums).map(\.id),
            ["a", "c", "b"]
        )
        XCTAssertEqual(
            AlbumBrowserOptions(primary: .rating, secondary: nil, direction: .ascending).arranging(albums).map(\.id),
            ["a", "c", "b"]
        )
        XCTAssertEqual(
            AlbumBrowserOptions(primary: .rating, secondary: nil, direction: .descending).arranging(albums).map(\.id),
            ["b", "c", "a"]
        )
    }

    func testMissingYearGenreAndRatingAlwaysSortLast() {
        let rated = makeAlbum(id: "r1", title: "One", genre: "Pop", year: "2015", rating: 3)
        let higher = makeAlbum(id: "r2", title: "Two", genre: "Blues", year: "2020", rating: 5)
        let missing = makeAlbum(id: "m", title: "Zero", genre: nil, year: "", rating: 0)
        let albums = [missing, rated, higher]

        for direction in [AlbumSortDirection.ascending, .descending] {
            XCTAssertEqual(
                AlbumBrowserOptions(primary: .year, secondary: nil, direction: direction).arranging(albums).last?.id,
                "m"
            )
            XCTAssertEqual(
                AlbumBrowserOptions(primary: .rating, secondary: nil, direction: direction).arranging(albums).last?.id,
                "m"
            )
            XCTAssertEqual(
                AlbumBrowserOptions(primary: .genre, secondary: nil, direction: direction).arranging(albums).last?.id,
                "m"
            )
        }
    }

    func testSecondarySortBreaksTiesAndPreservesInputOrderWhenEqual() {
        let a1 = makeAlbum(id: "1", title: "Same", artist: "Beta", year: "2020")
        let a2 = makeAlbum(id: "2", title: "Same", artist: "Alpha", year: "2020")
        let a3 = makeAlbum(id: "3", title: "Same", artist: "Alpha", year: "2020")
        let input = [a1, a2, a3]

        let sorted = AlbumBrowserOptions(primary: .title, secondary: .artist, direction: .ascending).arranging(input)
        XCTAssertEqual(sorted.map(\.id), ["2", "3", "1"])

        let noSecondary = AlbumBrowserOptions(primary: .title, secondary: nil, direction: .ascending).arranging(input)
        XCTAssertEqual(noSecondary.map(\.id), ["1", "2", "3"])
    }

    func testFavoritesOnlyKeepsAlbumsWithAtLeastOneFavoriteSong() {
        let nonFav = makeAlbum(id: "n", title: "Plain", favoriteTrack: false)
        let fav = AlbumInfo(
            id: "f", title: "Loved", year: "2021",
            rows: [
                TrackRow(id: "t1", title: "A", artist: "X", album: "Loved", number: "1", year: "2021", duration: "2:00", isFavorite: false),
                TrackRow(id: "t2", title: "B", artist: "X", album: "Loved", number: "2", year: "2021", duration: "2:00", isFavorite: true),
            ],
            durationMs: 240_000, artist: "X"
        )

        let filtered = AlbumBrowserOptions(favoritesOnly: true).arranging([nonFav, fav])
        XCTAssertEqual(filtered.map(\.id), ["f"])
    }

    func testPlaylistGridKeepsLibraryOrderByDefaultAndSortsBySongs() {
        func list(_ title: String, _ songs: Int) -> AlbumInfo {
            let rows = (0..<songs).map { TrackRow(id: "\(title)\($0)", title: "", artist: "", album: "", number: "", year: "", duration: "") }
            return AlbumInfo(id: title, title: title, year: "", rows: rows, durationMs: 0)
        }
        let lists = [list("B", 1), list("C", 3), list("A", 2)]
        var options = AlbumBrowserOptions.standard(for: .playlists)
        XCTAssertEqual(options.arranging(lists).map(\.title), ["B", "C", "A"])
        options.direction = .descending
        XCTAssertEqual(options.arranging(lists).map(\.title), ["A", "C", "B"])
        options.primary = .songs
        XCTAssertEqual(options.arranging(lists).map(\.title), ["C", "A", "B"])
        options.direction = .ascending
        options.secondary = .title
        XCTAssertEqual(options.arranging([list("D", 1), list("B", 1)]).map(\.title), ["B", "D"], "Ties follow the second key")
        options.primary = .title
        XCTAssertEqual(options.arranging(lists).map(\.title), ["A", "B", "C"])
        XCTAssertEqual(AlbumBrowserOptions.standard(for: .games).primary, .title)
    }
}
