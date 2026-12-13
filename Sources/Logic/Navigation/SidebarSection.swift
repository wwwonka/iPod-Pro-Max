import Foundation
import iPodKit
import MediaKit
import SwiftCrossUI

/// A section of the sidebar: a header that collapses it, then its rows.
struct SidebarSection {
    var title: String
    var rows: [Row]

    struct Row {
        var title: String
        var icon: String
        /// nil for placeholders ("No iPod connected", "New Playlist…"): dimmed, not selectable.
        var item: SidebarItem?
        /// iPods: an eject button at the row's right, as in the Finder.
        var ejectable = false
        var isFolder = false
        var children: [Row] = []
        /// Non-nil for subscribed playlists (`SUB-3`, `SUB-4`).
        var subscriptionID: String? = nil
        var sourcePluginID: String? = nil
        var isSyncing = false
        var hasError = false
        var errorTooltip: String? = nil
    }
}

/// Applies a persisted `SidebarItem.persistentName` order to a section's rows, keeping any new
/// items at the end and ignoring obsolete identifiers.
func orderedSidebarRows(_ rows: [SidebarSection.Row], order: [String]?) -> [SidebarSection.Row] {
    guard let order, !order.isEmpty else { return rows }
    var byKey: [String: SidebarSection.Row] = [:]
    var unkeyed: [SidebarSection.Row] = []
    for row in rows {
        if let name = row.item?.persistentName { byKey[name] = row }
        else { unkeyed.append(row) }
    }
    var result: [SidebarSection.Row] = []
    result.reserveCapacity(rows.count)
    for name in order {
        if let row = byKey.removeValue(forKey: name) { result.append(row) }
    }
    for row in rows {
        if let name = row.item?.persistentName, byKey[name] != nil { result.append(row) }
    }
    result.append(contentsOf: unkeyed)
    return result
}
