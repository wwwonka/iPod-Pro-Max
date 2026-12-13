import Foundation
import iPodKit
import MediaKit

func formatDuration(_ ms: Int) -> String {
    let s = ms / 1000
    return "\(s / 60):" + (s % 60 < 10 ? "0" : "") + "\(s % 60)"
}

/// Omits duration when total length rounds to 0 minutes (no "0 min" / "0 minutes").
func formattedAlbumDuration(durationMs: Int, fullUnits: Bool) -> String? {
    let totalMinutes = max(0, durationMs / 60_000)
    guard totalMinutes > 0 else { return nil }
    if totalMinutes >= 60 {
        let hours = totalMinutes / 60
        let mins = totalMinutes % 60
        if fullUnits {
            let h = "\(hours) hour\(hours == 1 ? "" : "s")"
            return mins > 0 ? "\(h), \(mins) minute\(mins == 1 ? "" : "s")" : h
        }
        let h = "\(hours) hr"
        return mins > 0 ? "\(h) \(mins) min" : h
    }
    if fullUnits {
        return "\(totalMinutes) minute\(totalMinutes == 1 ? "" : "s")"
    }
    return "\(totalMinutes) min"
}
