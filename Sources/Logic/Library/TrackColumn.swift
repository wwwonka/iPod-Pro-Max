import Foundation

/// A column of every list view. Which ones show is one choice for the whole app
/// (`ListAppearance.hiddenColumns`), made from the header's contextual menu.
public struct TrackColumn {
    public let id: String
    public let title: String
    public let value: KeyPath<TrackRow, String>
    /// Always shown, so a list can never end up without a column.
    public var locked = false
    /// Hidden in every list until the user adds it, settings saved before the column existed included.
    public var optional = false
    /// What a numeric column sorts on; 0 when unknown.
    public var number: KeyPath<TrackRow, Int>? = nil
    /// What a size column sorts on; 0 when unknown.
    public var byteCount: KeyPath<TrackRow, Int64>? = nil
    /// What a date column sorts on; nil when unknown.
    public var date: KeyPath<TrackRow, Date?>? = nil
    public var sortKind: TrackListSort.Kind? {
        if number != nil || byteCount != nil { return .number }
        if date != nil { return .date }
        return switch id {
        case "favorite", "sync", "status": nil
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
    public var menuTitle: String {
        switch id {
        case "number": "Track Number"
        case "discNumber": "Disc Number"
        default: title
        }
    }
}

public let trackColumns: [TrackColumn] = [
    TrackColumn(id: "sync", title: "", value: \.title, locked: true),
    TrackColumn(id: "number", title: "#", value: \.number),
    TrackColumn(id: "title", title: "Title", value: \.title, locked: true),
    TrackColumn(id: "artist", title: "Artist", value: \.artist),
    TrackColumn(id: "album", title: "Album", value: \.album),
    TrackColumn(id: "year", title: "Year", value: \.year),
    TrackColumn(id: "time", title: "Time", value: \.duration),
    TrackColumn(id: "dateAdded", title: "Date Added", value: \.addedText, date: \.dateAdded),
    TrackColumn(id: "albumArtist", title: "Album Artist", value: \.albumArtist, optional: true),
    TrackColumn(id: "genre", title: "Genre", value: \.genre, optional: true),
    TrackColumn(id: "composer", title: "Composer", value: \.composer, optional: true),
    TrackColumn(id: "discNumber", title: "Disc", value: \.discText, optional: true, number: \.discNumber),
    TrackColumn(id: "rating", title: "Rating", value: \.ratingText, optional: true, number: \.rating),
    TrackColumn(id: "comment", title: "Comments", value: \.comment, optional: true),
    TrackColumn(id: "grouping", title: "Grouping", value: \.grouping, optional: true),
    TrackColumn(id: "bpm", title: "BPM", value: \.bpmText, optional: true, number: \.bpm),
    TrackColumn(id: "bitrate", title: "Bit Rate", value: \.bitrateText, optional: true, number: \.bitrate),
    TrackColumn(id: "size", title: "Size", value: \.sizeText, optional: true, byteCount: \.fileSize),
    TrackColumn(id: "kind", title: "Kind", value: \.kindText, optional: true),
    TrackColumn(id: "dateModified", title: "Date Modified", value: \.modifiedText, optional: true, date: \.dateModified),
    TrackColumn(id: "trackCount", title: "Track Count", value: \.trackCountText, optional: true, number: \.trackCount),
    TrackColumn(id: "discCount", title: "Disc Count", value: \.discCountText, optional: true, number: \.discCount),
    TrackColumn(id: "compilation", title: "Compilation", value: \.compilationText, optional: true, number: \.compilationNumber),
    TrackColumn(id: "lyrics", title: "Lyrics", value: \.lyricsText, optional: true),
    TrackColumn(id: "section", title: "Section", value: \.section, optional: true),
    TrackColumn(id: "status", title: "Status", value: \.title),
    TrackColumn(id: "favorite", title: "", value: \.title, locked: true),
]

public enum SongFavorite {
    public static func isVisible(active: Bool, hovered: Bool, selected: Bool) -> Bool {
        active || hovered || selected
    }
}

public extension TrackRow {
    var discText: String { discNumber > 0 ? "\(discNumber)" : "" }
    /// One star per point, like the metadata editor; "" when the song isn't rated.
    var ratingText: String { String(repeating: "★", count: min(5, max(0, rating))) }
    var bpmText: String { bpm > 0 ? "\(bpm)" : "" }
    var bitrateText: String { bitrate > 0 ? "\(bitrate) kbps" : "" }
    var sizeText: String { fileSize > 0 ? ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file) : "" }
    var trackCountText: String { trackCount > 0 ? "\(trackCount)" : "" }
    var discCountText: String { discCount > 0 ? "\(discCount)" : "" }
    var compilationText: String { compilation ? "Yes" : "" }
    var compilationNumber: Int { compilation ? 1 : 0 }
    var lyricsText: String { lyricsPresent ? "Yes" : "" }

    /// The extension in capitals, with "(Lossless)" when the sound is lossless; "" when unknown.
    var kindText: String {
        let type = fileExtension.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard isLossless else { return type }
        return type.isEmpty ? "Lossless" : "\(type) (Lossless)"
    }

    /// The day the song was added, as `2026-11-13`; "" when unknown. Only computed for visible cells.
    var addedText: String { TrackRow.dayText(dateAdded) }
    /// The day the file was modified, as `2026-11-13`; "" when unknown.
    var modifiedText: String { TrackRow.dayText(dateModified) }

    private static func dayText(_ date: Date?) -> String {
        guard let date else { return "" }
        #if canImport(Darwin)
        var t = time_t(date.timeIntervalSince1970)
        var tm = Darwin.tm()
        localtime_r(&t, &tm)
        let year = Int(tm.tm_year) + 1900
        let month = Int(tm.tm_mon) + 1
        let day = Int(tm.tm_mday)
        return "\(year)-\(month < 10 ? "0" : "")\(month)-\(day < 10 ? "0" : "")\(day)"
        #else
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        guard let year = parts.year, let month = parts.month, let day = parts.day else { return "" }
        return "\(year)-\(month < 10 ? "0" : "")\(month)-\(day < 10 ? "0" : "")\(day)"
        #endif
    }
}
