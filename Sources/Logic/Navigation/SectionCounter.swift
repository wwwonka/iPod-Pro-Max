import Foundation

/// The counter beside a section's filter.
public enum SectionCounter {
    public enum Unit: String, Sendable { case songs = "song", playlists = "playlist", games = "game" }

    public static let empty = "No items"

    public static func text(_ count: Int, _ unit: Unit) -> String {
        count == 0 ? empty : "\(count) \(unit.rawValue)\(count == 1 ? "" : "s")"
    }

    /// Nil while nothing filters the section: neither text nor Only Favorites.
    public static func shown(_ count: Int, _ unit: Unit, query: String, favoritesOnly: Bool = false) -> String? {
        let filtering = favoritesOnly || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return filtering ? text(count, unit) : nil
    }
}
