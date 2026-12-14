import Foundation
import PlaybackKit

/// Copy, row formatting, and drag-out removal rules for the Up Next queue.
public enum PlayerQueueRules {
    public static let emptyText = "No tracks up next"
    public static let clearText = "Clear"
    public static let shuffleText = "Shuffle"
    public static let repeatText = "Repeat"

    public static func title(_ track: TrackRow, current: Bool) -> String {
        (current ? "▶  " : "") + (track.playbackTitle ?? track.title)
    }

    public static func repeatSymbol(for mode: PlaybackQueue.RepeatMode) -> String {
        mode == .one ? "repeat.1" : "repeat"
    }

    public static func movableIDs(_ selection: IndexSet, in rows: [TrackRow]) -> [String] {
        selection.filter { $0 > 0 && rows.indices.contains($0) }.map { rows[$0].id }
    }

    /// Escape always retains the group, including when the pointer ended outside the window.
    public static func removesAfterDrag(cancelled: Bool, hasTracks: Bool, deleting: Bool, droppedOutside: Bool) -> Bool {
        !cancelled && hasTracks && (deleting || droppedOutside)
    }
}
