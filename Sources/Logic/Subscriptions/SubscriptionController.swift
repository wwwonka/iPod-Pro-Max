import Foundation
import LibraryKit
import MediaKit
import PluginKit
import SubscriptionKit

/// Playlists of online services kept in the library (`SUB-1`…`SUB-16`): subscribing, importing the
/// user's own playlists, keeping them up to date and leaving them. `playlists` is what to show of
/// them, `edits` is how the user changes them.
@MainActor
public final class SubscriptionController {
    public let playlists: SubscribedPlaylists
    public let edits: OnlinePlaylistEdits
    /// The user's playlists at each service, as last listed, by plug-in.
    public private(set) var accountPlaylists: [String: [RemotePlaylistSummary]] = [:]

    /// The saved list was damaged; the message is for the user.
    public var onProblem: (String) -> Void = { _ in }
    /// Opens the page of a new subscription.
    var onSubscribed: (String) -> Void = { _ in }
    /// Songs about to leave the library, so they stop playing.
    var onSongsRemoved: (Set<String>) -> Void = { _ in }
    var onMusicSourceAdded: (PortableLibraryStore) -> Void {
        get { sync.onMusicSourceAdded }
        set { sync.onMusicSourceAdded = newValue }
    }

    private let session: LibrarySession
    private let services: any OnlineServices
    private let sync: SubscriptionSync

    init(session: LibrarySession, services: any OnlineServices, preferences: UserDefaults = .standard) {
        let playlists = SubscribedPlaylists(preferences: preferences, session: session)
        self.session = session
        self.services = services
        self.playlists = playlists
        edits = OnlinePlaylistEdits(playlists: playlists, services: services, session: session)
        sync = SubscriptionSync(playlists: playlists, services: services, session: session)
    }

    /// Shows the subscriptions saved with this library, then syncs them once the app has settled.
    func open(_ store: PortableLibraryStore) async {
        if await !playlists.open(store) {
            onProblem("Subscription list could not be read and has been reset. You can re-subscribe to your playlists at any time.")
        }
        sync.syncAllSoon()
    }

    /// Stops and saves everything before the app quits.
    func finish() async {
        await sync.finish()
        await playlists.finish()
    }

    // MARK: Staying up to date (`SUB-8`)

    /// The user opened this playlist: syncs it when that hasn't been done for a while.
    func opened(_ playlistID: String) {
        guard let entry = playlists[playlistID],
              SubscriptionLifecycle.shouldRefreshOnOpen(entry, isSyncing: playlists.isSyncing(playlistID)) else { return }
        sync.start(entry.id, .automatic)
    }

    public func refresh(_ playlistID: String) {
        if let entry = playlists[playlistID] { sync.start(entry.id, .refresh) }
    }

    // MARK: Downloading

    /// Downloads every song of these playlists that isn't here, or stops if some are downloading.
    public func toggleDownload(of playlistIDs: [String]) {
        guard let phase = playlists.download(of: playlistIDs), phase != .downloaded else { return }
        let stops = phase.isUnderWay
        for entry in playlistIDs.compactMap({ playlists[$0] }) {
            if stops { sync.stop(entry.id) } else { sync.downloadAll(of: entry.id) }
        }
    }

    /// Downloads this song, or stops if it is downloading.
    public func toggleDownload(of row: TrackRow, in playlistID: String) {
        guard let key = row.subscriptionKey, let entry = playlists[playlistID],
              let phase = playlists.download(of: row, in: playlistID) else { return }
        if phase.isUnderWay { sync.stopDownload(key, of: entry.id) } else { sync.download(key, of: entry.id) }
    }

    public func retry(song key: String, in playlistID: String) {
        if let entry = playlists[playlistID] { sync.download(key, of: entry.id) }
    }

    func simultaneousDownloadsChanged() { sync.applySimultaneousDownloads() }

    public func stop(_ playlistID: String) {
        if let entry = playlists[playlistID] { sync.stop(entry.id) }
    }

    // MARK: Subscribing (`SUB-1`)

    /// The playlist this text points to and the plug-in that reads it. Nil when it isn't an address.
    public func source(at text: String) -> (url: URL, plugin: DiscoveredPlugin?)? {
        guard let address = SubscriptionLifecycle.parseSourceURL(text) else { return nil }
        return (address.url, services.plugin(forPlaylistAt: address.trimmed) ?? services.plugin(forPlaylistAt: address.normalized))
    }

    /// `keepingUnofficialOut` applies only to a service that identifies unofficial songs.
    public func subscribe(to address: String, with plugin: DiscoveredPlugin, keepingUnofficialOut: Bool = true) async throws {
        let service = try services.ready(plugin)
        guard let url = SubscriptionLifecycle.parseSourceURL(address)?.url else {
            throw SubscribeError.unsupportedURL
        }
        let fetched: PlaylistFetchResult
        do { fetched = try await service.fetch(url: url) } catch { throw SubscribeError(error) }
        try await add(fetched, at: url, from: plugin, keepingUnofficialOut: keepingUnofficialOut)
    }

    /// Creates a playlist at the service, and subscribes to it.
    public func createPlaylist(named name: String, description: String?, pluginID: String) async throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw SubscribeError.fetchFailed("Enter a playlist name.") }
        let (plugin, service) = try services.ready(pluginID)
        let created: PlaylistCreateResult
        do {
            created = try await services.signedIn(to: plugin.id) {
                try await service.createPlaylist(request: PlaylistCreateRequest(name: name, description: description))
            }
        } catch { throw SubscribeError(error) }
        try await add(PlaylistFetchResult(playlist: created.playlist, tracks: []), at: created.url, from: plugin)
    }

    private func add(_ fetched: PlaylistFetchResult, at url: URL, from plugin: DiscoveredPlugin, show: Bool = true, asFavorites: Bool = false,
                     keepingUnofficialOut: Bool = true) async throws {
        guard let store = playlists.store else { throw SubscribeError.noLibrary }
        // Songs already downloaded are matched too, so they aren't downloaded twice (`SUB-10`).
        let folder = DownloadFolder(for: store)
        let created = SubscriptionLifecycle.makeSubscription(
            sourcePluginID: plugin.id, sourceName: plugin.name, sourceURL: url, fetched: fetched,
            existingTracks: await sync.songs(in: folder), downloadFolderPath: folder.url.path, syncFavorites: asFavorites,
            excludesUnofficialTracks: plugin.manifest?.identifiesUnofficialTracks == true ? keepingUnofficialOut : nil)
        let entry = created.entry
        playlists.add(entry)
        session.write("subscription") { cache in
            cache.playlists.append(created.playlist)
            if asFavorites { cache.favorite(created.initialTrackIDs) }
        }
        if show { onSubscribed(entry.playlistID.uuidString) }
        if let cover = entry.artworkURL { Task { await download(cover, for: entry.id, in: store.artwork) } }
        if created.hasMissingTracks { sync.start(entry.id, .subscribed) }
    }

    private func download(_ cover: URL, for id: UUID, in folder: URL) async {
        guard let saved = await AlbumArtworkCache(artworkDir: folder).jpegData(for: cover, artworkDir: folder) else { return }
        playlists.update(id) { $0.artworkKey = saved.key }
    }

    // MARK: Importing the user's playlists

    public struct ImportResult {
        public let importedCount: Int
        public let failed: [(title: String, error: String)]
    }

    /// The service's ids of the playlists already in the library.
    public func subscribedIDs(at pluginID: String) -> Set<String> {
        let inLibrary = Set((session.loaded?.cache.playlists ?? []).map(\.id))
        return Set(playlists.all.filter { $0.sourcePluginID == pluginID && inLibrary.contains($0.playlistID) }.map(\.sourcePlaylistID))
    }

    /// Lists the user's playlists at the service, and keeps them in `accountPlaylists`.
    public func loadAccountPlaylists(at pluginID: String) async throws -> [RemotePlaylistSummary] {
        let (plugin, service) = try services.ready(pluginID)
        do {
            let listed = try await services.signedIn(to: plugin.id) { try await service.listUserPlaylists() }
            let sorted = RemotePlaylistSummary.sortedForDisplay(listed)
            accountPlaylists[plugin.id] = sorted
            return sorted
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as PluginError where error.code == .cancelled {
            throw CancellationError()
        } catch let error as PluginError where error.code == .unauthorized {
            throw SubscribeError.unauthorized(plugin.manifest?.serviceName ?? plugin.name)
        } catch {
            throw SubscribeError(error)
        }
    }

    /// The user signed out: their playlists there are no longer theirs to see.
    func forgetAccountPlaylists(at pluginID: String) { accountPlaylists[pluginID] = nil }

    /// Subscribes to these playlists and opens the first one. One that fails doesn't stop the others.
    public func importPlaylists(_ chosen: [RemotePlaylistSummary], from plugin: DiscoveredPlugin, likedAsFavorites: Bool,
                                keepingUnofficialOut: Bool = true) async throws -> ImportResult {
        let service = try services.ready(plugin), already = subscribedIDs(at: plugin.id)
        var imported = 0, failed: [(title: String, error: String)] = []
        for item in chosen where !already.contains(item.id) {
            do {
                let fetched = try await services.signedIn(to: plugin.id, forPlaylist: item.id) { try await service.fetch(url: item.url) }
                try await add(fetched, at: item.url, from: plugin, show: imported == 0, asFavorites: likedAsFavorites && item.isLikedSongs,
                              keepingUnofficialOut: keepingUnofficialOut)
                imported += 1
            } catch {
                failed.append((item.title, SubscribeError(error).localizedDescription))
            }
        }
        return ImportResult(importedCount: imported, failed: failed)
    }

    // MARK: Unofficial songs

    public nonisolated static let keepUnofficialOutTitle = "Keep unofficial tracks out of library"

    /// Whether this playlist keeps them out. Nil when the option isn't shown: its service doesn't
    /// identify them, unless the option is already on, which must stay possible to turn off.
    public func keepsUnofficialOut(_ playlistID: String) -> Bool? {
        guard let entry = playlists[playlistID] else { return nil }
        if entry.excludesUnofficialTracks == true { return true }
        return services.plugin(entry.sourcePluginID)?.manifest?.identifiesUnofficialTracks == true ? false : nil
    }

    public func setKeepsUnofficialOut(_ on: Bool, of playlistID: String) {
        guard let current = playlists[playlistID],
              let entry = playlists.update(current.id, { $0.excludesUnofficialTracks = on }) else { return }
        sync.writeUnlisted(of: entry)
        // Songs saved before the service said which are official.
        if on { sync.backfillAuthenticity(of: entry.id) }
    }

    /// The same, asked of a tile of the All Playlists grid. A folder or a playlist of the user's own
    /// has no option; a subscription has it whether or not it holds songs.
    public func keepsUnofficialOut(gridTile id: String) -> Bool? {
        keepsUnofficialOut(SubscribedPlaylists.playlistID(inGrid: id))
    }

    public func setKeepsUnofficialOut(_ on: Bool, gridTile id: String) {
        setKeepsUnofficialOut(on, of: SubscribedPlaylists.playlistID(inGrid: id))
    }

    // MARK: Leaving (`SUB-16`)

    /// The playlist becomes one of the user's own, with its songs.
    public func unsubscribeKeepingMusic(_ playlistID: String) {
        guard let entry = leave(playlistID) else { return }
        session.write("subscription") { cache in
            if let index = cache.playlists.firstIndex(where: { $0.id == entry.playlistID }) {
                cache.playlists[index].subscriptionID = nil
                cache.playlists[index].unlistedTrackIDs = nil
            }
        }
    }

    /// Removes the playlist, and the songs it brought that no other playlist has.
    public func unsubscribeRemovingMusic(_ playlistID: String) {
        guard let entry = leave(playlistID) else { return }
        let folder = playlists.store.map(DownloadFolder.init(for:))
        let initialPlan = SubscriptionLifecycle.planRemoveEverything(
            for: entry, allPlaylists: session.loaded?.cache.playlists ?? [], allTracks: session.loaded?.cache.tracks ?? [], downloadFolder: folder?.url)
        onSongsRemoved(Set(initialPlan.playbackTrackIDs.map(\.uuidString)))
        let candidateIDs = Set(entry.tracks.compactMap(\.libraryTrackID))
        let candidateTracks = session.loaded?.cache.tracks ?? []
        SubscriptionFinalization.writeAndTrashUnreferenced(
            session: session,
            folder: folder,
            candidateIDs: candidateIDs,
            candidateTracks: candidateTracks,
            removeTracksOnlyInFolder: true
        ) { cache in
            cache.playlists.removeAll { $0.id == entry.playlistID }
        }
    }

    private func leave(_ playlistID: String) -> SubscriptionEntry? {
        guard let entry = playlists[playlistID] else { return nil }
        sync.stop(entry.id, forGood: true)
        playlists.remove(entry.id)
        return entry
    }
}
