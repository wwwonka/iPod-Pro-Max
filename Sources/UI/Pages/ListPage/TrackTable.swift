import Foundation
import iPodKit
import MediaKit
import SwiftCrossUI

// SwiftCrossUI's `Table` builds a widget per cell and lays every row out on each update: 5,000
// songs meant 30,000 views and seconds per sidebar click. On macOS the tracks go in a plain
// NSTableView instead, which only makes the visible rows and reuses them while scrolling.

/// A column of every list view. Which ones show is one choice for the whole app
/// (`ListAppearance.hiddenColumns`), made from the header's contextual menu.
struct TrackColumn {
    var id: String
    var title: String
    /// In points for fixed columns, and a share of the remaining width when below 1.
    var width: Double
    var value: KeyPath<TrackRow, String>
    /// Always shown, so a list can never end up without a column.
    var locked = false
    /// The name in the header's menu, when the header itself is too short to read alone.
    var menuTitle: String { id == "number" ? "Track Number" : title }
}

let trackColumns: [TrackColumn] = [
    TrackColumn(id: "favorite", title: "", width: 18, value: \.title, locked: true),
    TrackColumn(id: "number", title: "#", width: 36, value: \.number),
    TrackColumn(id: "title", title: "Title", width: 0.4, value: \.title, locked: true),
    TrackColumn(id: "artist", title: "Artist", width: 0.3, value: \.artist),
    TrackColumn(id: "album", title: "Album", width: 0.3, value: \.album),
    TrackColumn(id: "year", title: "Year", width: 56, value: \.year),
    TrackColumn(id: "time", title: "Time", width: 56, value: \.duration),
    TrackColumn(id: "dateAdded", title: "Date Added", width: 96, value: \.addedText),
    TrackColumn(id: "status", title: "Status", width: 84, value: \.title),
    TrackColumn(id: "sync", title: "", width: 18, value: \.title, locked: true),
]
let columns = trackColumns
let favoriteColumn = 0

/// The title column carries the cover and the lyrics mark.
let titleColumn = 2
let statusColumn = 8
let syncColumn = 9

func subscriptionStatusPresentation(for state: SubscribedTrackState) -> (text: String, tooltip: String, isError: Bool) {
    switch state {
    case .available(false):
        return ("✓", "In Library", false)
    case .available(true):
        return ("▶ YouTube", "Downloaded from YouTube", false)
    case .waiting:
        return ("…", "Waiting to download", false)
    case .searching(let resolver):
        return ("Searching…", "Searching \(resolver)…", false)
    case .downloading(let resolver, let progress):
        let pct = Int((progress * 100).rounded())
        return (pct > 0 ? "\(pct)%" : "Downloading…", "Downloading from \(resolver) (\(pct)%)", false)
    case .notFound:
        return ("!", "Not found in any download source", true)
    case .failed(let reason):
        return ("⚠ Failed", reason, true)
    case .noDownloadSource:
        return ("⊘ No Source", "Enable a download source in Settings › Advanced", true)
    }
}

extension TrackRow {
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

/// The icon of a row's favorite state, in the style chosen in Settings.
@MainActor
func favoriteSymbol(_ favorite: Bool) -> String {
    let icon = ListAppearance.shared.favoriteIcon
    return favorite ? icon.filled : icon.outline
}

extension Array {
    /// O(1) identity check: true when both arrays share one buffer (copies, not equal values).
    /// Lets each native table skip reloading on redraws that didn't change its rows.
    func sameStorage(as other: [Element]) -> Bool {
        count == other.count
            && withUnsafeBufferPointer { a in other.withUnsafeBufferPointer { a.baseAddress == $0.baseAddress } }
    }
}

#if !canImport(AppKitBackend) && !canImport(GtkBackend) && !canImport(WinUIBackend)
    struct TrackTable: View {
        /// Not kept when nil yet: the generic Table rebuilds anyway.
        var rows: [TrackRow]?
        var isActive = true
        var viewKey = ""
        var sortScope = ""
        var listKind: TrackListKind = .allSongs
        var onToggleFavorite: (([String], Bool) -> Void)?
        var subscriptionPlaylistID: String? = nil
        var subscriptionStates: [String: SubscribedTrackState] = [:]
        var subscriptionRevision: Int = 0
        var onRetrySubscribedTrack: ((String, String) -> Void)? = nil
        var removeTitle = "Remove from Playlist"

        var body: some View {
            Table(rows ?? []) {
                TableColumn(columns[0].title, value: columns[0].value)
                TableColumn(columns[1].title, value: columns[1].value)
                TableColumn(columns[2].title, value: columns[2].value)
                TableColumn(columns[3].title, value: columns[3].value)
                TableColumn(columns[4].title, value: columns[4].value)
                TableColumn(columns[5].title, value: columns[5].value)
            }
        }
    }
#endif
