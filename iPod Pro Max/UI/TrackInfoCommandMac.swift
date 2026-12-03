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
#endif
