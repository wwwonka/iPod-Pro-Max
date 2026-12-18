import Foundation

/// A column of every list view. Which ones show is one choice for the whole app
/// (`ListAppearance.hiddenColumns`), made from the header's contextual menu.
public struct TrackColumn {
    public let id: String
    public let title: String
    public let value: KeyPath<TrackRow, String>
    /// Always shown, so a list can never end up without a column.
    public var locked = false
    public var sortKind: TrackListSort.Kind? {
        switch id {
        case "favorite", "sync", "status": nil
        case "dateAdded": .date
        case "time": .duration
        default: .text
        }
    }

    public func isVisible(hidden: Set<String>, favorites: Bool, sync: Bool) -> Bool {
        switch id {
        case "favorite": favorites
        case "sync": sync
        case "status": false // Downloads are drawn by the collection page.
        default: locked || !hidden.contains(id)
        }
    }

    /// The name in the header's menu, when the header itself is too short to read alone.
    public var menuTitle: String { id == "number" ? "Track Number" : title }
}

public let trackColumns: [TrackColumn] = [
    TrackColumn(id: "sync", title: "", value: \.title, locked: true),
    TrackColumn(id: "number", title: "#", value: \.number),
    TrackColumn(id: "title", title: "Title", value: \.title, locked: true),
    TrackColumn(id: "artist", title: "Artist", value: \.artist),
    TrackColumn(id: "album", title: "Album", value: \.album),
    TrackColumn(id: "year", title: "Year", value: \.year),
    TrackColumn(id: "time", title: "Time", value: \.duration),
    TrackColumn(id: "dateAdded", title: "Date Added", value: \.addedText),
    TrackColumn(id: "status", title: "Status", value: \.title),
    TrackColumn(id: "favorite", title: "", value: \.title, locked: true),
]

public enum SongFavorite {
    public static func isVisible(active: Bool, hovered: Bool, selected: Bool) -> Bool {
        active || hovered || selected
    }
}

public extension TrackRow {
    /// The day the song was added, as `2026-11-13`; "" when unknown. Only computed for visible cells.
    var addedText: String {
        guard let dateAdded else { return "" }
        #if canImport(Darwin)
        var t = time_t(dateAdded.timeIntervalSince1970)
        var tm = Darwin.tm()
        localtime_r(&t, &tm)
        let year = Int(tm.tm_year) + 1900
        let month = Int(tm.tm_mon) + 1
        let day = Int(tm.tm_mday)
        return "\(year)-\(month < 10 ? "0" : "")\(month)-\(day < 10 ? "0" : "")\(day)"
        #else
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: dateAdded)
        guard let year = parts.year, let month = parts.month, let day = parts.day else { return "" }
        return "\(year)-\(month < 10 ? "0" : "")\(month)-\(day < 10 ? "0" : "")\(day)"
        #endif
    }
}
