import AppLogic
import Foundation
import MediaKit
import SubscriptionKit
import SwiftCrossUI

// SwiftCrossUI's `Table` builds a widget per cell and lays every row out on each update: 5,000
// songs meant 30,000 views and seconds per sidebar click. On macOS the tracks go in a plain
// NSTableView instead, which only makes the visible rows and reuses them while scrolling.

#if canImport(AppKitBackend)
let columns = trackColumns
#else
/// The other platforms gain the optional columns when they are ported.
let columns = trackColumns.filter { !$0.optional }
#endif
let syncColumn = 0

/// The title column carries the cover and the lyrics mark.
let titleColumn = 2
let statusColumn = columns.firstIndex { $0.id == "status" }!
let favoriteColumn = columns.firstIndex { $0.id == "favorite" }!

func subscriptionStatusPresentation(for state: SubscribedTrackState) -> (text: String, tooltip: String, isError: Bool) {
    switch state {
    case .available(false):
        return ("✓", "In Library", false)
    case .available(true):
        return ("▶ YouTube", "Downloaded from YouTube", false)
    case .notDownloaded:
        return ("", "Not downloaded", false)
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

/// The icon of a row's favorite state, in the style chosen in Settings.
@MainActor
func favoriteSymbol(_ favorite: Bool) -> String {
    let icon = AppModel.shared.appearance.favoriteIcon
    return favorite ? icon.filled : icon.outline
}

#if !canImport(AppKitBackend) && !canImport(GtkBackend) && !canImport(WinUIBackend)
    struct TrackTable: View {
        /// Not kept when nil yet: the generic Table rebuilds anyway.
        var rows: [TrackRow]?
        var isActive = true
        var viewKey = ""
        var sortScope = ""
        var listKind: TrackListKind = .allSongs
        var trackControls: TrackControls? = nil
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
