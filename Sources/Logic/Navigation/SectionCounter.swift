import Foundation

/// The counter beside a section's filter.
public enum SectionCounter {
    public enum Unit: String, Sendable { case songs = "song", playlists = "playlist", games = "game" }

    public static let empty = "No items"

    public static func text(_ count: Int, _ unit: Unit) -> String {
        count == 0 ? empty : "\(count) \(unit.rawValue)\(count == 1 ? "" : "s")"
    }

    /// Nil while nothing filters the section: neither text nor Only Favorites. `count` is only worked
    /// out when the counter shows.
    public static func shown(_ count: @autoclosure () -> Int, _ unit: Unit, query: String,
                             favoritesOnly: Bool = false) -> String? {
        let filtering = favoritesOnly || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return filtering ? text(count(), unit) : nil
    }
}

/// The songs of a grid's albums, added up once for each list shown.
struct SongTotal {
    private var albums: [AlbumInfo] = []
    private var total = 0
    /// How many times the albums were walked, for the tests.
    private(set) var passes = 0

    mutating func of(_ albums: [AlbumInfo]) -> Int {
        if !albums.sameStorage(as: self.albums) {
            self.albums = albums
            total = albums.reduce(0) { $0 + $1.rows.count }
            passes += 1
        }
        return total
    }
}
