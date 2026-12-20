#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import SwiftCrossUI

@MainActor private var subscriptions: SubscriptionController { AppModel.shared.subscriptions }

/// Uses the album page itself, with the existing playlist action/reorder coordinator.
struct PlaylistPage: NSViewRepresentable {
    var playlist: PlaylistInfo
    var rows: [TrackRow]
    /// The search that hides all of the playlist's songs, if one does.
    var hidingSearch: String?
    var coverURL: URL?
    var artworkFolder: URL?
    var playlists: [PlaylistInfo]
    var revision: Int
    var onPlay: (TrackRow, [TrackRow]) -> Void
    var onToggleFavorite: ([String], Bool) -> Void
    var onAddToPlaylist: ([String], String) -> Void
    var onRemoveFromPlaylist: ([String], String) -> Void
    var onReorder: (([String], Int) -> Void)?
    var onSelection: ([String]) -> Void
    var options: CollectionOptions
    var onFilter: (String) -> Void
    var onChoice: (AlbumBrowserMenu.Choice) -> Void
    var onChangeCover: () -> Void
    var onRename: (String) -> Void
    /// True when the page sits over the grid it was opened from (defaults to `onBack != nil` when omitted).
    var overGrid: Bool? = nil
    /// Back action triggered by the Back button or AppKit two-finger swipe.
    var onBack: (() -> Void)? = nil
    var backInNavigationBar = false
    /// Opened from another page (not reached from the sidebar): shows the Back chevron.
    var hasParentPage = false

    /// The id of the playlist's tile in the All Playlists grid.
    var gridID: String { SubscribedPlaylists.gridID(of: playlist.id) }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> AlbumPageView {
        let view = AlbumPageView()
        Self.connect(view, to: context.coordinator)
        return view
    }
    static func connect(_ view: AlbumPageView, to c: Coordinator) {
        view.configurePlaylist(c.actions)
        view.downloadPhase = { [weak c] in c.flatMap { subscriptions.playlists.download(of: $0.subscribedIDs) } }
        view.table.downloadPhase = { [weak c] row in c.flatMap { subscriptions.playlists.download(of: row, in: $0.playlistID) } }
        view.table.onDownload = { [weak c] row in if let c { subscriptions.toggleDownload(of: row, in: c.playlistID) } }
        subscriptions.playlists.downloadsDidChange.observe(c) { [weak view] in view?.refreshDownloads() }
    }
    func updateNSView(_ view: AlbumPageView, context: Context) { update(view, coordinator: context.coordinator) }
    func update(_ view: AlbumPageView, coordinator c: Coordinator) {
        let actions = c.actions
        let subscription = subscriptions.playlists[playlist.id]
        actions.rows = rows; actions.sourceRows = rows
        actions.currentPlaylistID = playlist.id
        actions.playlists = playlists
        actions.onPlay = onPlay; actions.artworkFolder = artworkFolder
        actions.onToggleFavorite = onToggleFavorite
        actions.onAddToPlaylist = onAddToPlaylist
        actions.onRemoveFromPlaylist = onRemoveFromPlaylist
        actions.onReorderPlaylist = onReorder
        actions.onSelectionChange = onSelection
        actions.subscriptionPlaylistID = subscription == nil ? nil : playlist.id
        let samePlaylist = c.playlistID == playlist.id
        let changed = c.playlistID != playlist.id || !c.rows.sameStorage(as: rows) && c.rows != rows
        if changed {
            c.duration = rows.reduce(0) { total, row in
                total + row.duration.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) } * 1000
            }
            c.rows = rows
        }
        c.playlistID = playlist.id; c.onChangeCover = onChangeCover
        // A folder shows its own cover or the folder symbol; a playlist falls back to its first song.
        let isFolder = playlist.isFolder
        c.isFolder = isFolder; c.artworkFolder = artworkFolder
        // The same empty state as the other sections, drawn inside the page under its header.
        view.emptyState = options.emptyState ?? PlaylistKind(isFolder: isFolder, isSubscribed: subscription != nil).emptyState(search: hidingSearch)
        // Subscribed playlists this page refreshes: itself, or a folder's subscribed children.
        let subscribedIDs = isFolder
            ? playlists.filter { $0.parentID == playlist.id && $0.subscriptionID != nil }.map(\.id)
            : (subscription == nil ? [] : [playlist.id])
        c.subscribedIDs = subscribedIDs
        let album = AlbumInfo(id: gridID, title: playlist.name, year: "",
                              genre: nil,
                              artworkKey: coverURL?.deletingPathExtension().lastPathComponent,
                              rows: rows, durationMs: c.duration,
                              artist: subscription.map { _ in "Playlist" } ?? (isFolder ? "Playlist Folder" : "Playlist"),
                              sourcePluginID: subscription?.sourcePluginID, notes: subscription?.description,
                              link: subscription.flatMap { URL(string: $0.sourceURL) },
                              ownerName: subscription?.owner, ownerLink: subscription?.ownerURL,
                              placeholderSymbol: PlaylistArtwork.symbol(isFolder: isFolder))
        c.album = album; c.onPlay = onPlay; c.folder = artworkFolder
        let isOverGrid = overGrid ?? (onBack != nil)
        if !isOverGrid {
            view.onBack = { [onBack] in onBack?() }
            view.onCancel = { [weak view, onBack] in
                if view?.dismissFilterIfNeeded() != true { onBack?() }
            }
        }
        view.showControls(scope: .playlist(playlist.id), options: options, count: rows.count,
                          onText: onFilter, onChoice: onChoice)
        view.configurePlaylist(actions, overGrid: isOverGrid, backInNavigationBar: backInNavigationBar,
                               hasHistory: hasParentPage)
        // A refresh keeps the cover on screen until its replacement is ready.
        view.show(album, image: c.coverURL == coverURL || samePlaylist ? c.image : nil, folder: artworkFolder,
                  onPlay: onPlay, onToggleFavorite: onToggleFavorite)
        view.onDownload = subscribedIDs.isEmpty ? nil : { [weak c] in if let c { subscriptions.toggleDownload(of: c.subscribedIDs) } }
        view.refreshDownloads()
        view.onCollectionMenu = { [weak c] menu in c?.appendActions(to: menu) }
        c.onRename = onRename
        c.playlistName = playlist.name
        view.onRefresh = subscribedIDs.isEmpty ? nil : { [weak c] in c?.refresh() }
        view.setRefreshing(c.isRefreshing)
        view.onEdit = { [weak c, weak view] in
            guard let c, let view, let window = view.window else { return }
            c.edit(on: window, cover: view.cover.image, view: view)
        }
        guard c.coverURL != coverURL || c.needsInitialCover
            || (coverURL == nil && view.cover.image !== c.placeholder(for: view)) else { return }
        c.needsInitialCover = false
        c.loadCover(coverURL, into: view, keepCurrent: samePlaylist && c.image != nil)
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: AlbumPageView, context: Context) -> ViewSize {
        ViewSize(proposal.width ?? 800, proposal.height ?? 600)
    }
    /// Fills a page opened from a tile, whose cover shows until the full-size one is ready.
    func open(in view: AlbumPageView, tileCover: NSImage?, coordinator c: Coordinator) {
        Self.connect(view, to: c)
        if coverURL != nil, let tileCover {
            c.playlistID = playlist.id
            c.image = tileCover
        }
        update(view, coordinator: c)
    }
    @MainActor final class Coordinator: NSObject {
        let actions = TrackTable.Coordinator()
        var playlistID = ""
        var rows: [TrackRow] = []
        var duration = 0
        var album: AlbumInfo?
        var folder: URL?
        var onPlay: (TrackRow, [TrackRow]) -> Void = { _, _ in }
        var onChangeCover: () -> Void = {}
        var onRename: (String) -> Void = { _ in }
        var playlistName = ""
        var isFolder = false
        var artworkFolder: URL?
        var subscribedIDs: [String] = []
        var isRefreshing: Bool {
            subscribedIDs.contains { id in
                subscriptions.playlists.isSyncing(id)
            }
        }
        func placeholder(for view: NSView) -> NSImage {
            AlbumArtwork.placeholder(symbol: PlaylistArtwork.symbol(isFolder: isFolder), for: view)
        }
        /// The file's bytes behind the cover on screen: a refresh that writes the same picture
        /// again (often under a new name) changes nothing on screen.
        private var coverDigest: Int?
        /// `keepCurrent` (a refresh of the same playlist): the cover stays until the new one is
        /// ready, and changes with a fade only if the picture really differs.
        func loadCover(_ coverURL: URL?, into view: AlbumPageView, keepCurrent: Bool = false) {
            load?.cancel(); self.coverURL = coverURL
            if !keepCurrent { image = nil; coverDigest = nil; view.cover.image = placeholder(for: view) }
            guard let coverURL else {
                if keepCurrent, image != nil { ImageDrop.crossfade(view.cover.layer) }
                image = nil; coverDigest = nil; view.cover.image = placeholder(for: view)
                return
            }
            load = Task { [weak self, weak view] in
                let digest = await Task.detached(priority: .utility) { (try? Data(contentsOf: coverURL))?.hashValue }.value
                guard !Task.isCancelled, let self, self.coverURL == coverURL else { return }
                if keepCurrent, digest != nil, digest == self.coverDigest { return }
                let image = await ThumbnailStore.shared.image(coverURL, pixels: 700)
                guard !Task.isCancelled, let view, self.coverURL == coverURL, let album = self.album else { return }
                if keepCurrent { ImageDrop.crossfade(view.cover.layer) }
                self.image = image; self.coverDigest = digest
                view.cover.image = image ?? self.placeholder(for: view)
                view.show(album, image: image, folder: self.folder, onPlay: self.onPlay,
                          onToggleFavorite: self.actions.onToggleFavorite)
            }
        }
        func edit(on window: NSWindow, cover: NSImage?, view: AlbumPageView) {
            let id = playlistID, original = playlistName
            let subscription = subscriptions.playlists[id]
            let subscribed = subscription != nil
            let originalDescription = subscription.flatMap { (AppModel.shared.plugins.plugin($0.sourcePluginID)?.manifest?.canEditPlaylistDescriptions == true) ? ($0.description ?? "") : nil }
            let originalUnofficial = subscriptions.keepsUnofficialOut(id)
            PlaylistEditSheet.present(on: window, name: original, cover: cover, canChangeCover: true,
                                      description: originalDescription,
                                      keepsUnofficialOut: originalUnofficial) { [weak self, weak view] name, image, description, keepsUnofficialOut in
                if name != original { self?.onRename(name) }
                if let description, description != originalDescription {
                    subscriptions.edits.setDescription(description, of: id)
                }
                if let keepsUnofficialOut, keepsUnofficialOut != originalUnofficial {
                    subscriptions.setKeepsUnofficialOut(keepsUnofficialOut, of: id)
                }
                guard let image else { return }
                if subscribed { subscriptions.edits.setCover(image, of: id); return }
                guard let folder = self?.artworkFolder else { return }
                Task { @MainActor [weak self, weak view] in
                    guard let url = await PlaylistCovers.shared.set(id, from: image, artworkFolder: folder),
                          let self, let view, self.playlistID == id else { return }
                    self.loadCover(url, into: view)
                }
            }
        }
        var needsInitialCover = true
        var coverURL: URL?
        var image: NSImage?
        var load: Task<Void, Never>?
        deinit { load?.cancel() }
        func appendActions(to menu: NSMenu) {
            guard subscriptions.playlists[playlistID] != nil else { return }
            menu.addItem(.separator())
            let syncing = subscriptions.playlists.isSyncing(playlistID)
            for (title, selector) in [(syncing ? "Stop Refresh" : "Refresh Playlist", #selector(refresh)),
                                      ("Change Artwork…", #selector(changeCover))] {
                let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
                item.target = self; menu.addItem(item)
            }
            if let on = subscriptions.keepsUnofficialOut(playlistID) {
                let item = NSMenuItem(title: SubscriptionController.keepUnofficialOutTitle,
                                      action: #selector(toggleUnofficial), keyEquivalent: "")
                item.target = self; item.state = on ? .on : .off; menu.addItem(item)
            }
        }
        @objc private func toggleUnofficial(_ sender: NSMenuItem) {
            subscriptions.setKeepsUnofficialOut(sender.state != .on, of: playlistID)
        }
        @objc func refresh() {
            // One button for the playlist, or for every subscribed playlist in the folder.
            let stop = isRefreshing
            for id in subscribedIDs {
                if stop { subscriptions.stop(id) }
                else { subscriptions.refresh(id) }
            }
        }
        @objc private func changeCover() { onChangeCover() }
    }
}
#endif
