#if canImport(AppKitBackend)
import AppKit
import AppLogic

/// A menu keeps the songs it opened on, even if table selection changes before the click.
@MainActor final class ArtistSongMenu: NSObject {
    private weak var table: ArtistTrackList.ArtistQueueTable?
    private var songs: [TrackRow] = []

    init(_ table: ArtistTrackList.ArtistQueueTable) { self.table = table }

    func make(songs: [TrackRow]?) -> NSMenu {
        self.songs = songs ?? table?.selectedSongs() ?? []
        let menu = NSMenu()
        for spec in ArtistSongs.menu(for: self.songs, playlists: table?.artistCoordinator?.playlists ?? []) {
            let action: Selector?
            switch spec {
            case .play: action = #selector(play)
            case .next: action = #selector(nextInQueue)
            case .append: action = #selector(appendQueue)
            case .playlists: action = nil
            case .reveal: action = #selector(reveal)
            }
            let item = NSMenuItem(title: spec.title, action: action, keyEquivalent: "")
            if action != nil { item.target = self }
            if case .playlists(let choices) = spec {
                let submenu = NSMenu()
                for playlist in choices {
                    let choice = NSMenuItem(title: playlist.name, action: #selector(addToPlaylist(_:)), keyEquivalent: "")
                    choice.representedObject = playlist.id
                    choice.target = self
                    submenu.addItem(choice)
                }
                item.submenu = submenu
            }
            menu.addItem(item)
            if case .play = spec { menu.addItem(.separator()) }
        }
        let info = TrackInfoCommand.menuItem(for: self.songs)
        let batch = BatchLookupCommand.menuItem(for: self.songs)
        if info != nil || batch != nil {
            menu.addItem(.separator())
            if let batch { menu.addItem(batch) }
            if let info { menu.addItem(info) }
        }
        return menu
    }

    @objc private func play() {
        guard let first = songs.first, let c = table?.artistCoordinator else { return }
        c.onPlay(first, c.songs.tracks)
    }
    @objc private func nextInQueue() { enqueue(next: true) }
    @objc private func appendQueue() { enqueue(next: false) }
    private func enqueue(next: Bool) {
        guard let c = table?.artistCoordinator else { return }
        AppModel.shared.playback.enqueue(songs, covers: c.artworkFolder, next: next)
    }
    @objc private func addToPlaylist(_ sender: NSMenuItem) {
        guard let c = table?.artistCoordinator, let id = sender.representedObject as? String, !songs.isEmpty else { return }
        c.onAddToPlaylist(songs.map(\.id), id)
    }
    @objc private func reveal() {
        let urls = songs.compactMap { $0.path.map { URL(fileURLWithPath: $0) } }
        if !urls.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(urls) }
    }
}
#endif
