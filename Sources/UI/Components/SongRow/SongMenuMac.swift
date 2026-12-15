#if canImport(AppKitBackend)
import AppKit
import AppLogic

/// One AppKit menu shared across song lists, album headers and artist views.
/// Retains the songs and actions it opened on so selection changes cannot retarget a click.
@MainActor final class SongRowMenu: NSObject {
    struct Actions {
        var play: ([TrackRow]) -> Void = { _ in }
        var shuffle: ([TrackRow]) -> Void = { _ in }
        var playNext: (([TrackRow]) -> Void)?
        var addToQueue: (([TrackRow]) -> Void)?
        var addToPlaylist: ([String], String) -> Void = { _, _ in }
        var removeFromPlaylist: () -> Void = {}
        var download: (Bool) -> Void = { _ in }
        var trackInfo: (([TrackRow]) -> Void)?
        var choosePhoto: () -> Void = {}
        var send: (String) -> Void = { _ in }
    }

    private var songs: [TrackRow] = []
    private var artworkFolder: URL?
    private var actions = Actions()

    func make(
        songs: [TrackRow],
        playlists: [SongMenu.PlaylistChoice] = [],
        artworkFolder: URL? = nil,
        context: SongMenu.Context,
        actions: Actions
    ) -> NSMenu? {
        let items = SongMenu.items(for: songs, playlists: playlists, context: context)
        guard !items.isEmpty else { return nil }
        self.songs = songs
        self.artworkFolder = artworkFolder
        self.actions = actions

        let menu = NSMenu()
        menu.autoenablesItems = false
        for spec in items {
            menu.addItem(makeItem(spec))
        }
        return menu
    }

    private func makeItem(_ spec: SongMenu.Item) -> NSMenuItem {
        switch spec {
        case .separator:
            return .separator()
        case .play(let title):
            return item(title, #selector(play))
        case .shuffle(let title):
            return item(title, #selector(shuffle))
        case .playNext:
            return item(spec.title, #selector(nextInQueue))
        case .addToQueue:
            return item(spec.title, #selector(appendQueue))
        case .addToPlaylist(let choices):
            let parent = NSMenuItem(title: spec.title, action: nil, keyEquivalent: "")
            let submenu = NSMenu()
            for choice in choices {
                let entry = item(choice.title, #selector(addToPlaylist(_:)))
                entry.representedObject = choice.id
                submenu.addItem(entry)
            }
            parent.submenu = submenu
            return parent
        case .removeFromPlaylist(let title):
            return item(title, #selector(removeFromPlaylist))
        case .revealInFinder:
            return item(spec.title, #selector(reveal))
        case .download(let title, let stopsActive):
            let entry = item(title, #selector(download(_:)))
            entry.representedObject = stopsActive
            return entry
        case .copySongInfo(let info):
            let entry = item(spec.title, #selector(copySongInfo(_:)))
            entry.representedObject = info
            return entry
        case .batchLookup:
            return item(spec.title, #selector(batchLookup))
        case .trackInfo(let title):
            return item(title, #selector(trackInfo))
        case .choosePhoto(let title):
            return item(title, #selector(choosePhoto))
        case .sendToDevice(let id, let title, let enabled):
            let entry = item(title, #selector(send(_:)))
            entry.representedObject = id
            entry.isEnabled = enabled
            return entry
        }
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
        entry.target = self
        return entry
    }

    @objc private func play() { actions.play(songs) }
    @objc private func shuffle() { actions.shuffle(songs) }
    @objc private func nextInQueue() { enqueue(next: true) }
    @objc private func appendQueue() { enqueue(next: false) }
    private func enqueue(next: Bool) {
        if let custom = next ? actions.playNext : actions.addToQueue {
            custom(songs)
        } else {
            AppModel.shared.playback.enqueue(songs, covers: artworkFolder, next: next)
        }
    }
    @objc private func addToPlaylist(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, !songs.isEmpty else { return }
        actions.addToPlaylist(songs.map(\.id), id)
    }
    @objc private func removeFromPlaylist() { actions.removeFromPlaylist() }
    @objc private func reveal() {
        let urls = songs.compactMap { $0.path.map { URL(fileURLWithPath: $0) } }
        if !urls.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(urls) }
    }
    @objc private func download(_ sender: NSMenuItem) {
        actions.download((sender.representedObject as? Bool) ?? false)
    }
    @objc private func copySongInfo(_ sender: NSMenuItem) {
        guard let info = sender.representedObject as? String else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(info, forType: .string)
    }
    @objc private func batchLookup() {
        let local = songs.filter { $0.path != nil }
        if !local.isEmpty { AppModel.shared.metadata.fillMissing(local) }
    }
    @objc private func trackInfo() {
        if let custom = actions.trackInfo { custom(songs) }
        else { TrackInfoCommand.open(songs) }
    }
    @objc private func choosePhoto() { actions.choosePhoto() }
    @objc private func send(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { actions.send(id) }
    }
}
#endif
