import AppLogic
import Foundation

#if canImport(AppKit)
import AppKit

/// ⌘I / "Get Info" for the active table, album grid, or artist sidebar: tracks which view
/// holds focus so the menu bar Edit › Track Info matches what the user selected.
@MainActor enum TrackInfoCommand {
    private static var provider: (() -> [TrackRow])?
    /// Every song the focused view lists, in order: one song's Get Info opens within them, so
    /// the editor's ‹ › step through the list.
    private static var listing: (() -> [TrackRow])?

    static func register(_ current: @escaping () -> [TrackRow], listing all: (() -> [TrackRow])? = nil) {
        provider = current
        listing = all
    }

    static func currentSelection() -> [TrackRow] {
        provider?() ?? []
    }

    static func handle(_ event: NSEvent, _ rows: () -> [TrackRow]) -> Bool {
        guard event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
              event.charactersIgnoringModifiers?.lowercased() == "i" else { return false }
        open(rows())
        return true
    }

    static func open(_ rows: [TrackRow]) {
        guard !rows.isEmpty else { return }
        if rows.count == 1, let all = listing?(), let index = all.firstIndex(where: { $0.id == rows[0].id }) {
            MetadataEditorController.shared.open(rows: all, index: index)
            return
        }
        MetadataEditorController.shared.open(rows: rows, indices: Array(rows.indices))
    }

    static func menuItem(for rows: [TrackRow]) -> NSMenuItem? {
        guard !rows.isEmpty else { return nil }
        Target.shared.rows = rows
        let item = NSMenuItem(title: TrackInfoSelection.title(count: rows.count), action: #selector(Target.fire(_:)), keyEquivalent: "")
        item.target = Target.shared
        return item
    }

    @MainActor private final class Target: NSObject {
        static let shared = Target()
        var rows: [TrackRow] = []
        @objc func fire(_ sender: NSMenuItem) { TrackInfoCommand.open(rows) }
    }
}

/// Triggers album-grouped metadata & lyrics lookup for a song/album/artist selection.
@MainActor enum BatchLookupCommand {
    static func menuItem(for rows: [TrackRow]) -> NSMenuItem? {
        let localRows = rows.filter { $0.path != nil }
        guard !localRows.isEmpty else { return nil }
        Target.shared.rows = localRows
        let item = NSMenuItem(
            title: "Fetch Metadata & Album Art",
            action: #selector(Target.fire(_:)),
            keyEquivalent: ""
        )
        item.target = Target.shared
        return item
    }

    @MainActor private final class Target: NSObject {
        static let shared = Target()
        var rows: [TrackRow] = []
        @objc func fire(_ sender: NSMenuItem) { AppModel.shared.metadata.fillMissing(rows) }
    }
}

@MainActor enum CollectionContextMenu {
    /// The unofficial songs option of a subscribed playlist, and how to change it.
    struct UnofficialOption {
        var on: Bool
        var set: (Bool) -> Void
    }

    static func menu(
        title: String?,
        tracks: [TrackRow],
        onPlay: @escaping (TrackRow, [TrackRow]) -> Void,
        unofficial: UnofficialOption? = nil
    ) -> NSMenu? {
        let infoItem = TrackInfoCommand.menuItem(for: tracks)
        let batchItem = BatchLookupCommand.menuItem(for: tracks)
        let playable = tracks.contains { $0.path != nil }
        let syncConnected = !tracks.isEmpty && AppModel.shared.devices.selection.isConnected
        guard playable || infoItem != nil || batchItem != nil || syncConnected || unofficial != nil else { return nil }
        let menu = NSMenu()
        if playable {
            let suffix = title.map { " \"\($0)\"" } ?? ""
            Target.shared.tracks = tracks
            Target.shared.onPlay = onPlay

            let playItem = NSMenuItem(title: "Play\(suffix)", action: #selector(Target.play(_:)), keyEquivalent: "")
            playItem.target = Target.shared
            menu.addItem(playItem)

            let shuffleItem = NSMenuItem(title: "Shuffle\(suffix)", action: #selector(Target.shuffle(_:)), keyEquivalent: "")
            shuffleItem.target = Target.shared
            menu.addItem(shuffleItem)
        }
        if syncConnected {
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            Target.shared.tracks = tracks
            let state = AppModel.shared.devices.selection.state(forTrackIDs: tracks.map(\.id))
            let include = state != .all
            let syncTitle = include ? "Check for iPod Sync" : "Uncheck for iPod Sync"
            let syncItem = NSMenuItem(title: syncTitle, action: #selector(Target.toggleSync(_:)), keyEquivalent: "")
            syncItem.target = Target.shared
            syncItem.representedObject = include
            menu.addItem(syncItem)
        }
        if let unofficial {
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            Target.shared.setUnofficial = unofficial.set
            let item = NSMenuItem(title: SubscriptionController.keepUnofficialOutTitle,
                                  action: #selector(Target.toggleUnofficial(_:)), keyEquivalent: "")
            item.target = Target.shared
            item.state = unofficial.on ? .on : .off
            menu.addItem(item)
        }
        if infoItem != nil || batchItem != nil {
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            if let batchItem { menu.addItem(batchItem) }
            if let infoItem { menu.addItem(infoItem) }
        }
        return menu
    }

    @MainActor private final class Target: NSObject {
        static let shared = Target()
        var tracks: [TrackRow] = []
        var onPlay: (TrackRow, [TrackRow]) -> Void = { _, _ in }
        var setUnofficial: (Bool) -> Void = { _ in }

        @objc func toggleUnofficial(_ sender: NSMenuItem) { setUnofficial(sender.state != .on) }

        @objc func play(_ sender: NSMenuItem) {
            playTracksInOrder(tracks, onPlay: onPlay)
        }

        @objc func shuffle(_ sender: NSMenuItem) {
            shuffleTracks(tracks, onPlay: onPlay)
        }

        @objc func toggleSync(_ sender: NSMenuItem) {
            let include = (sender.representedObject as? Bool) ?? true
            AppModel.shared.devices.selection.setIncluded(include, trackIDs: tracks.map(\.id))
        }
    }
}
#endif
