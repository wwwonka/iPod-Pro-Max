import AppLogic
import Foundation

/// Track Info (⌘I) for any selection: songs, albums or artists all resolve to the songs they hold.
/// Platform-neutral; each backend only says what is selected and opens the editor with the result.
enum TrackInfoSelection {
    /// The songs a selection edits: editable files only, each once, in order.
    static func songs(_ groups: [[TrackRow]]) -> [TrackRow] {
        var seen = Set<String>()
        return groups.joined().filter { $0.path != nil && seen.insert($0.id).inserted }
    }

    /// "Track Info", or "Track Info (12 Tracks)".
    static func title(count: Int) -> String {
        count > 1 ? "Track Info (\(count) Tracks)" : "Track Info"
    }
}
