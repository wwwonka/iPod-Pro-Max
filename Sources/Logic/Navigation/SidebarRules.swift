import Foundation

/// The sidebar's interaction rules, platform-neutral: which rows drag, where a dragged playlist
/// lands, what a finished drag does, and which actions a playlist row offers. Each UI backend
/// (AppKit, GTK, WinUI) only maps pointer events to these inputs and draws the result.
/// Everything is O(rows) per pointer move and allocation-light, since it runs on every drag event.
public enum SidebarRules {
    // MARK: Dragging

    /// A row drags when it can move somewhere: it has siblings, sits in a folder, or is a playlist
    /// (which can always go into a folder or onto an iPod).
    public static func canDrag(siblingCount: Int, inFolder: Bool, isPlaylist: Bool) -> Bool {
        siblingCount > 1 || inFolder || isPlaylist
    }

    /// The pointer left sideways (towards the content or an iPod): stop reordering.
    public static func isHorizontalIntent(dx: Double, dy: Double) -> Bool {
        let dx = abs(dx), dy = abs(dy)
        return dx > 28 && dx > dy * 1.5
    }

    /// Whether the pointer is still over the dragged row's group. A top-level section has no
    /// lower bound (the end of the list counts); a folder ends half a row below its last child.
    public static func isInsideGroup(pointerY: Double, top: Double, bottom: Double, rowHeight: Double, groupIsFolder: Bool) -> Bool {
        guard pointerY >= top - rowHeight * 0.5 else { return false }
        return !groupIsFolder || pointerY <= bottom + rowHeight * 0.5
    }

    /// Insertion points between rows (`spans` = each row's minY/maxY, top to bottom): index 0
    /// above the first row, `i + 1` below row `i`. Returns the one nearest `y`.
    public static func nearestInsertion(spans: [(minY: Double, maxY: Double)], to y: Double) -> (index: Int, y: Double)? {
        guard let first = spans.first else { return nil }
        var best = (index: 0, y: first.minY)
        var bestDistance = abs(first.minY - y)
        for (offset, span) in spans.enumerated() {
            let distance = abs(span.maxY - y)
            if distance < bestDistance {
                best = (offset + 1, span.maxY)
                bestDistance = distance
            }
        }
        return best
    }

    /// The slot whose middle is nearest `midY`, with blocks of `heights` stacked from `top`
    /// in their current (dragged) order.
    public static func nearestSlot(midY: Double, heights: [Double], top: Double) -> Int? {
        var y = top
        var best: Int?
        var bestDistance = Double.infinity
        for (index, height) in heights.enumerated() {
            let distance = abs(midY - (y + height * 0.5))
            if distance < bestDistance { best = index; bestDistance = distance }
            y += height
        }
        return best
    }

    // MARK: Dropping

    /// What a released drag does (`SidebarDragSession.finish`).
    public enum Drop: Equatable, Sendable {
        case none
        case sendToDevice(playlistID: String, deviceID: String)
        /// `index` nil: at the end of the folder, keeping list order.
        case moveToFolder(playlistID: String, folderID: String?, index: Int?)
        case reorder(from: Int, to: Int)
    }

    public enum TrackDropTarget: Equatable, Sendable {
        case device(String)
        case favorites
        case playlist(String)
    }

    public static func trackDropTarget(for item: SidebarItem?, isFolder: Bool) -> TrackDropTarget? {
        switch item {
        case .device(let id): .device(id)
        case .favorites: .favorites
        case .playlist(let id) where !isFolder: .playlist(id)
        default: nil
        }
    }

    // MARK: Keyboard

    public enum KeyAction: Equatable, Sendable {
        case rename
        case unsubscribe
    }

    public static func keyAction(keyCode: UInt16, isPlaylist: Bool, isSubscribed: Bool) -> KeyAction? {
        if (keyCode == 36 || keyCode == 76), isPlaylist { return .rename }
        if (keyCode == 51 || keyCode == 117), isPlaylist, isSubscribed { return .unsubscribe }
        return nil
    }

    // MARK: Row actions

    public struct EntryMenuItem: Equatable, Sendable {
        public let persistentName: String
        public let title: String
        public let checked: Bool
        public let enabled: Bool
    }

    public static let showInSidebarTitle = "Show in Sidebar"

    /// Entries for Music's "Show in Sidebar" menu, or nil when the row doesn't open it.
    @MainActor
    public static func musicSidebarMenuEntries(
        isMusicSection: Bool,
        nodeTitle: String,
        itemPersistentName: String?,
        hidden: [String]?
    ) -> [EntryMenuItem]? {
        guard isMusicSection else { return nil }
        let isLibraryRow = itemPersistentName.map(SidebarEntries.music.contains) ?? false
        let isMusicHeader = itemPersistentName == nil && nodeTitle == "Music"
        guard isLibraryRow || isMusicHeader else { return nil }
        let visibleCount = SidebarEntries.visible(hidden: hidden).count
        return SidebarEntries.music.compactMap { name in
            guard let item = SidebarItem(persistentName: name) else { return nil }
            let shown = SidebarEntries.isVisible(name, hidden: hidden)
            return EntryMenuItem(
                persistentName: name,
                title: item.title,
                checked: shown,
                enabled: !(shown && visibleCount == 1)
            )
        }
    }

    public enum PlaylistAction: Equatable, Sendable {
        case stop, refresh, openSource(name: String), rename, delete, unsubscribe
        case keepUnofficialOut(on: Bool)

        public var title: String {
            switch self {
            case .stop: "Stop"
            case .refresh: "Refresh"
            case .openSource(let name): "Open in \(name)"
            case .rename: "Rename"
            case .delete: "Delete"
            case .unsubscribe: "Unsubscribe…"
            case .keepUnofficialOut: SubscriptionController.keepUnofficialOutTitle
            }
        }
    }

    /// A playlist row's context menu, in order; nil marks a separator.
    /// `sourceName` is the subscription's service, nil for a playlist of the user's own.
    /// `keepsUnofficialOut`: the state of that option, nil when the playlist doesn't offer it.
    public static func actions(subscribed: Bool, syncing: Bool, sourceName: String?,
                               keepsUnofficialOut: Bool? = nil) -> [PlaylistAction?] {
        guard subscribed else { return [.rename, .delete] }
        var actions: [PlaylistAction?] = [syncing ? .stop : .refresh]
        if let sourceName { actions.append(.openSource(name: sourceName)) }
        if let keepsUnofficialOut { actions.append(.keepUnofficialOut(on: keepsUnofficialOut)) }
        actions += [.rename, nil, .unsubscribe]
        return actions
    }
}

/// The Music section's Library entries and which of them the user shows, as in Apple Music's
/// "Edit Sidebar". Names are `SidebarItem.persistentName`; the same on every platform.
public enum SidebarEntries {
    /// Every Library entry, in its default order.
    public static let music = ["recentMusic", "artists", "albums", "music", "favorites", "soundtracks", "classical"]
    /// Entries a new library keeps hidden until the user turns them on.
    public static let hiddenByDefault: [String] = ["soundtracks", "classical"]

    /// The entries the user sees, in default order; `hidden` nil means the defaults.
    public static func visible(_ all: [String] = music, hidden: [String]?) -> [String] {
        let hidden = Set(hidden ?? hiddenByDefault)
        return all.filter { !hidden.contains($0) }
    }

    public static func isVisible(_ name: String, hidden: [String]?) -> Bool {
        !(hidden ?? hiddenByDefault).contains(name)
    }

    /// Shows or hides one entry; the last visible entry cannot be hidden. Returns the new hidden list.
    public static func toggling(_ name: String, in all: [String] = music, hidden: [String]?) -> [String] {
        var set = Set(hidden ?? hiddenByDefault)
        if set.contains(name) {
            set.remove(name)
        } else if visible(all, hidden: hidden).count > 1 {
            set.insert(name)
        }
        return all.filter(set.contains)
    }

    /// The entry to show instead of `current` once it is hidden; nil when `current` stays visible.
    public static func replacement(for current: String, in all: [String] = music, hidden: [String]?) -> String? {
        guard all.contains(current), !isVisible(current, hidden: hidden) else { return nil }
        let shown = visible(all, hidden: hidden)
        return shown.contains("albums") ? "albums" : shown.first
    }
}
