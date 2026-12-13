import AppLogic
import DefaultBackend
import DeviceKit
import Foundation
import iPodKit
import MediaKit
import SwiftCrossUI
#if canImport(AppKitBackend)
    import AppKit
    import UniformTypeIdentifiers
#endif

extension ContentView {
#if canImport(AppKitBackend)
    func createPlaylist() {
        guard !scanning, !playlistSaving, portableLibrary != nil else { return }
        let alert = NSAlert()
        alert.messageText = "New Playlist"
        alert.informativeText = "Choose a name for your playlist."
        let field = NSTextField(string: "")
        field.placeholderString = "Playlist name"
        field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        session.createPlaylist(base: name, uniqueName: false)
    }

    func createVideoPlaylist() {
        guard !scanning, !playlistSaving, portableLibrary != nil else { return }
        let alert = NSAlert()
        alert.messageText = "New Video Playlist"
        alert.informativeText = "Choose a name for your video playlist."
        let field = NSTextField(string: "")
        field.placeholderString = "Video playlist name"
        field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        session.createVideoPlaylist(named: field.stringValue)
    }
#endif
    func addTracksToPlaylist(_ ids: [String], _ playlistID: String) {
        session.addTracks(ids, toPlaylist: playlistID)
    }

    func removeTracksFromPlaylist(_ ids: [String], _ playlistID: String) {
        session.removeTracks(ids, fromPlaylist: playlistID)
    }

    func pickCoverImage(forPlaylistID id: String) {
        #if canImport(AppKitBackend)
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if #available(macOS 11.0, *) {
            panel.allowedContentTypes = [.image]
        } else {
            panel.allowedFileTypes = ["jpg", "jpeg", "png", "heic", "tiff", "webp", "bmp", "gif"]
        }
        panel.prompt = "Choose Cover"
        panel.message = "Choose an image (converted to 1:1 sRGB JPEG, 300–640 px, ≤ 256 KB)."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        SubscriptionController.shared.setPlaylistArtwork(playlistID: id, imageURL: url)
        #endif
    }

    func createNewPlaylist(isFolder: Bool) {
        let id = session.createPlaylist(base: isFolder ? "New Folder" : "New Playlist", isFolder: isFolder)
        selection = .playlist(id)
        editingPlaylistID = id
    }

    func renamePlaylist(_ id: String, to name: String) {
        session.renamePlaylist(id, to: name)
    }

    func sendPlaylist(_ id: String, toDevice device: String) {
        let trackIDs = session.trackIDs(forPlaylist: id)
        guard !trackIDs.isEmpty else { return }
        _ = MusicTransfer.shared.onDrop(trackIDs, device)
    }

    func movePlaylist(_ id: String, toFolder folderID: String?, atIndex insertIndex: Int? = nil) {
        session.movePlaylist(id, toFolder: folderID, atIndex: insertIndex)
    }

    func reorderPlaylistTracks(_ ids: [String], to targetRow: Int) {
        guard let playlistID = selectedPlaylistID else { return }
        session.reorderTracks(ids, to: targetRow, inPlaylist: playlistID)
    }

    var selectedPlaylistID: String? {
        if case .playlist(let id) = selection { return id }
        return nil
    }

    func addVideosToPlaylist(_ ids: [String], _ playlistID: String) {
        session.addVideos(ids, toPlaylist: playlistID)
    }

    func removeVideosFromPlaylist(_ ids: [String], _ playlistID: String) {
        session.removeVideos(ids, fromPlaylist: playlistID)
    }

    var selectedVideoPlaylistID: String? {
        if case .videoPlaylist(let id) = selection { return id }
        return nil
    }

    func unsubscribePlaylist(_ id: String) {
        guard let playlist = library?.playlists.first(where: { $0.id == id }),
              playlist.subscriptionID != nil else { return }
        Task {
            await presentAlert(
                "Unsubscribe from “\(playlist.name)”?\n\nYou can keep this playlist and its downloaded music in your library, or remove the playlist and move its downloaded files to the Trash."
            ) {
                Button("Unsubscribe and Keep Music") {
                    SubscriptionController.shared.unsubscribeKeepMusic(playlistID: id)
                }
                Button("Unsubscribe and Remove Everything") {
                    SubscriptionController.shared.unsubscribeRemoveEverything(playlistID: id)
                    if selectedPlaylistID == id {
                        navigationSelection.wrappedValue = .music
                    }
                }
                Button("Cancel") {}
            }
        }
    }
#if canImport(AppKitBackend)
    func installSubscriptionPasteMonitor() {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard flags == .command,
                  event.charactersIgnoringModifiers?.lowercased() == "v" else {
                return event
            }
            let responder = NSApp.keyWindow?.firstResponder
            if responder is NSText || responder is NSTextView {
                return event
            }
            guard let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !clip.isEmpty,
                  let matched = SubscriptionController.shared.matchSource(for: clip),
                  matched.plugin != nil else {
                return event
            }
            Task { @MainActor in
                AppCommands.newSubscriptionWithURL?(matched.url.absoluteString)
            }
            return nil
        }
    }

    func renamePlaylist(_ id: String) {
        guard let playlist = library?.playlists.first(where: { $0.id == id }) else { return }
        let alert = NSAlert(); alert.messageText = "Rename Playlist"
        let field = NSTextField(string: playlist.name); field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        alert.accessoryView = field; alert.addButton(withTitle: "Rename"); alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        renamePlaylist(id, to: field.stringValue)
    }

    func deletePlaylist(_ id: String) {
        guard let playlist = library?.playlists.first(where: { $0.id == id }) else { return }
        if playlist.subscriptionID != nil {
            unsubscribePlaylist(id)
            return
        }
        let alert = NSAlert(); alert.messageText = "Delete Playlist?"
        alert.informativeText = "Delete “\(playlist.name)”? Your music files won't be deleted."
        alert.addButton(withTitle: "Delete"); alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        session.deletePlaylist(id)
        navigationSelection.wrappedValue = .music
    }

    func renameVideoPlaylist(_ id: String) {
        guard let playlist = library?.videoPlaylists.first(where: { $0.id == id }) else { return }
        let alert = NSAlert(); alert.messageText = "Rename Video Playlist"
        let field = NSTextField(string: playlist.name); field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        alert.accessoryView = field; alert.addButton(withTitle: "Rename"); alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        session.renameVideoPlaylist(id, to: field.stringValue)
    }

    func deleteVideoPlaylist(_ id: String) {
        guard let playlist = library?.videoPlaylists.first(where: { $0.id == id }) else { return }
        let alert = NSAlert(); alert.messageText = "Delete Video Playlist?"
        alert.informativeText = "Delete “\(playlist.name)”? Your video files won't be deleted."
        alert.addButton(withTitle: "Delete"); alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        session.deleteVideoPlaylist(id)
        navigationSelection.wrappedValue = .videos
    }
#endif
    /// The albums of the current cover-grid page: all of them, or one shelf's.
    /// The All Playlists grid: the playlists and folders at the top level (or in the open folder),
    /// in the sidebar's order, each with its cover and songs.
    func playlistGridItems(_ library: Library) -> [AlbumInfo] {
        let folder = library.artworkFolder
        func songs(_ playlist: PlaylistInfo) -> [TrackRow] {
            playlist.isFolder
                ? library.playlists.filter { $0.parentID == playlist.id }.flatMap { SubscriptionController.shared.rows(for: $0, library: library) }
                : SubscriptionController.shared.rows(for: playlist, library: library)
        }
        func coverKey(_ playlist: PlaylistInfo, _ rows: [TrackRow]) -> String? {
            let sub = SubscriptionController.shared.subscription(forPlaylistID: playlist.id)
            let url = sub.flatMap { SubscriptionController.shared.artworkURL(for: $0) }
                ?? PlaylistCovers.shared.url(for: playlist.id, artworkFolder: folder)
            // The grid finds covers by a key under the artwork folder.
            if let url, let base = folder?.standardizedFileURL.path, url.standardizedFileURL.path.hasPrefix(base + "/") {
                return String(url.standardizedFileURL.deletingPathExtension().path.dropFirst(base.count + 1))
            }
            return playlist.isFolder ? nil : rows.first(where: { $0.artworkKey != nil })?.artworkKey
        }
        return library.playlists.filter { $0.parentID == playlistGridFolder }.map { playlist in
            let rows = songs(playlist)
            let sub = SubscriptionController.shared.subscription(forPlaylistID: playlist.id)
            return AlbumInfo(id: "playlist:" + playlist.id, title: playlist.name, year: "", genre: nil,
                             artworkKey: coverKey(playlist, rows), rows: rows, durationMs: 0,
                             artist: playlist.isFolder ? "Playlist Folder" : (sub?.owner ?? ""),
                             sourcePluginID: sub?.sourcePluginID,
                             placeholderSymbol: PlaylistArtwork.symbol(isFolder: playlist.isFolder))
        }
    }

    /// A folder opens its own grid; a playlist opens its page.
    func openPlaylistGridItem(_ id: String, library: Library) {
        let playlistID = id.hasPrefix("playlist:") ? String(id.dropFirst("playlist:".count)) : id
        guard let playlist = library.playlists.first(where: { $0.id == playlistID }) else { return }
        // Exactly as a click in the sidebar: the same navigation, so the same page in the same state.
        if playlist.isFolder { playlistGridFolder = playlist.id } else { navigationSelection.wrappedValue = .playlist(playlist.id) }
    }

    func gridAlbums(_ library: Library) -> [AlbumInfo] {
        selection.albumShelf.map { library.shelfAlbums[$0] ?? [] } ?? library.albums
    }

    /// The lists whose rows are songs: only those show the favorite icon.
    var showsFavoriteIcon: Bool {
        switch selection {
        case .music, .favorites, .recentMusic, .albums, .soundtracks, .classical, .playlist: return true
        default: return false
        }
    }

    /// The icon changes at once (`ListAppearance`); the library is saved and reindexed behind it.
    /// The selection is left as it is.
    func setFavorite(_ favorite: Bool, ids: [String]? = nil) {
        session.setFavorite(favorite, ids: ids ?? selectedSongIDs)
    }
}
