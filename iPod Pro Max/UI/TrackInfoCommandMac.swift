#if canImport(AppKitBackend)
import AppKit

/// Wires a native list (artists, an artist's songs, the album grid) to Track Info: its context
/// menu item, ⌘I, and the File menu's Track Info while it is the list the user is in.
@MainActor enum TrackInfoCommand {
    /// Opens the metadata editor on these songs: one song, or a batch.
    static func open(_ rows: [TrackRow]) {
        guard !rows.isEmpty else { return }
        MetadataEditorController.shared.open(rows: rows, indices: Array(rows.indices))
    }

    /// Makes the File menu's Track Info act on `selection` (called when the list takes focus).
    static func register(_ selection: @escaping () -> [TrackRow]) {
        AppCommands.canOpenTrackInfo = { !selection().isEmpty }
        AppCommands.openTrackInfo = { open(selection()) }
    }

    /// The context menu item, or nil when nothing editable is selected.
    static func menuItem(for rows: [TrackRow]) -> NSMenuItem? {
        guard !rows.isEmpty else { return nil }
        let item = NSMenuItem(title: TrackInfoSelection.title(count: rows.count), action: #selector(Target.fire(_:)), keyEquivalent: "")
        item.target = Target.shared
        item.representedObject = rows.map(\.id)
        Target.shared.rows = rows
        return item
    }

    /// True when the event is ⌘I and the selection was opened.
    static func handle(_ event: NSEvent, _ selection: () -> [TrackRow]) -> Bool {
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
              event.charactersIgnoringModifiers?.lowercased() == "i" else { return false }
        let rows = selection()
        guard !rows.isEmpty else { return false }
        open(rows)
        return true
    }

    @MainActor private final class Target: NSObject {
        static let shared = Target()
        var rows: [TrackRow] = []
        @objc func fire(_ sender: NSMenuItem) { TrackInfoCommand.open(rows) }
    }
}

@MainActor enum CollectionContextMenu {
    static func menu(
        title: String?,
        tracks: [TrackRow],
        artworkFolder: URL?,
        onPlay: @escaping (TrackRow, [TrackRow]) -> Void
    ) -> NSMenu? {
        let infoItem = TrackInfoCommand.menuItem(for: tracks)
        let playable = tracks.contains { $0.path != nil }
        guard playable || infoItem != nil else { return nil }
        let menu = NSMenu()
        if playable {
            let suffix = title.map { " \"\($0)\"" } ?? ""
            Target.shared.tracks = tracks
            Target.shared.artworkFolder = artworkFolder
            Target.shared.onPlay = onPlay

            let playItem = NSMenuItem(title: "Play\(suffix)", action: #selector(Target.play(_:)), keyEquivalent: "")
            playItem.target = Target.shared
            menu.addItem(playItem)

            let shuffleItem = NSMenuItem(title: "Shuffle\(suffix)", action: #selector(Target.shuffle(_:)), keyEquivalent: "")
            shuffleItem.target = Target.shared
            menu.addItem(shuffleItem)
        }
        if let infoItem {
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            menu.addItem(infoItem)
        }
        return menu
    }

    @MainActor private final class Target: NSObject {
        static let shared = Target()
        var tracks: [TrackRow] = []
        var artworkFolder: URL?
        var onPlay: (TrackRow, [TrackRow]) -> Void = { _, _ in }

        @objc func play(_ sender: NSMenuItem) {
            playTracksInOrder(tracks, artworkFolder: artworkFolder, onPlay: onPlay)
        }

        @objc func shuffle(_ sender: NSMenuItem) {
            shuffleTracks(tracks, artworkFolder: artworkFolder, onPlay: onPlay)
        }
    }
}
#endif
