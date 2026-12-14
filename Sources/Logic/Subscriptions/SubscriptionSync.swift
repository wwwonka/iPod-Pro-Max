import Foundation
import LibraryKit
import MediaKit
import PluginKit
import SubscriptionKit

/// Brings subscribed playlists up to date: reads them at their service, downloads the songs that
/// are missing, and puts both in the library as they arrive.
@MainActor
final class SubscriptionSync {
    /// How much a sync tries, from what made it start.
    enum Reason {
        /// The app opened, or the user opened the playlist.
        case automatic
        /// A new subscription: songs that failed before are tried again.
        case subscribed
        /// The user asked: also looks for better versions of the songs already here.
        case refresh
        /// One song only, by its key.
        case song(String)
    }

    var onMusicSourceAdded: (PortableLibraryStore) -> Void = { _ in }

    private let playlists: SubscribedPlaylists
    private let services: any OnlineServices
    private let session: LibrarySession
    private var engine: SubscriptionEngine?
    private var running: [UUID: Task<Void, Never>] = [:]
    private var launch: Task<Void, Never>?

    init(playlists: SubscribedPlaylists, services: any OnlineServices, session: LibrarySession) {
        self.playlists = playlists
        self.services = services
        self.session = session
    }

    private var libraryTracks: [LibraryTrack] { session.loaded?.cache.tracks ?? [] }

    // MARK: Starting and stopping

    /// Syncs every playlist, one after the other, once the app has settled.
    func syncAllSoon() {
        guard launch == nil, !playlists.all.isEmpty else { return }
        launch = Task(priority: .utility) {
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            for id in playlists.all.map(\.id) {
                guard !Task.isCancelled else { return }
                if running[id] == nil { await run(id, .automatic) }
            }
        }
    }

    /// Starts over when this playlist was already syncing.
    func start(_ id: UUID, _ reason: Reason) {
        running[id]?.cancel()
        running[id] = Task(priority: .utility) { await run(id, reason) }
    }

    func stop(_ id: UUID) {
        running[id]?.cancel()
        running[id] = nil
        playlists.endAllActivity(id)
    }

    /// Stops everything and waits for it.
    func finish() async {
        launch?.cancel()
        for task in running.values { task.cancel() }
        for task in running.values { await task.value }
        running = [:]
    }

    // MARK: One sync

    private func run(_ id: UUID, _ reason: Reason) async {
        guard let store = playlists.store, let entry = playlists[id], let engine = readyEngine() else { return }
        let folder = DownloadFolder(for: store)
        if folder.isFallback { playlists.setDownloadNotice("Custom download folder unavailable — using iPod storage.") }
        addAsMusicSource(folder, of: store)

        playlists.beginActivity(id)
        let before = await songs(in: folder)
        var retry = true, upgrade = false, song: String?
        switch reason {
        case .automatic: retry = false
        case .subscribed: break
        case .refresh: upgrade = true
        case .song(let key): song = key
        }
        let result = await engine.sync(
            subscription: entry,
            existingTracks: before,
            downloadFolder: folder.url,
            artworkDir: store.artwork,
            qualityPolicy: services.downloadQuality,
            retryFailedCooldownOverride: retry,
            attemptQualityUpgrades: upgrade,
            singleTrackKey: song,
            onTrackReady: { [weak self] in await self?.songReady($1, replacing: $2, items: $0, of: id) },
            onCheckpointSave: { [weak self] in await self?.checkpoint($0, added: $1, of: id) },
            onProgress: { [weak self] in await self?.show($0) }
        )
        if !Task.isCancelled { running[id] = nil }
        apply(result, to: id, tracksBefore: before, folder: folder)
    }

    private func readyEngine() -> SubscriptionEngine? {
        if engine == nil { engine = services.makeDownloadHost().map { SubscriptionEngine(host: $0) } }
        return engine
    }

    /// The library's songs, after adding those already in the folder, so nothing is downloaded twice.
    func songs(in folder: DownloadFolder) async -> [LibraryTrack] {
        guard let store = playlists.store else { return [] }
        let known = libraryTracks
        let found = await folder.songs(missingFrom: known, artworkFolder: store.artwork)
        guard !found.isEmpty else { return known }
        playlists.addReadySongs(found)
        session.write("subscription") { DownloadFolder.add(found, to: &$0) }
        return known + found
    }

    private func addAsMusicSource(_ folder: DownloadFolder, of store: PortableLibraryStore) {
        guard !folder.isFallback else { return }
        Task {
            guard await Task.detached(priority: .utility, operation: { folder.becomeMusicSource(of: store) }).value else { return }
            onMusicSourceAdded(store)
            playlists.announce()
        }
    }

    // MARK: What a sync brings

    private func show(_ progress: SubscriptionSyncProgress) {
        playlists.setDownloads((progress.downloadStats.active, progress.downloadStats.totalToDownload), of: progress.subscriptionID)
        playlists.update(progress.subscriptionID, songs: .live(progress.liveStates), saved: false) { entry in
            entry.tracks = progress.entries
            entry.lastError = progress.errorBanner
            if let url = progress.artworkURL { entry.artworkURL = url }
            if let key = progress.artworkKey { entry.artworkKey = key }
        }
    }

    private func songReady(_ song: LibraryTrack, replacing replaced: UUID?, items: [SubscribedTrackEntry], of id: UUID) {
        playlists.addReadySongs([song], replacing: [replaced].compactMap { $0 })
        guard let entry = playlists.update(id, songs: .reset, { $0.tracks = items }) else { return }
        write([song], to: entry)
    }

    private func checkpoint(_ items: [SubscribedTrackEntry], added: [LibraryTrack], of id: UUID) {
        playlists.addReadySongs(added)
        guard let entry = playlists.update(id, { $0.tracks = items }), !added.isEmpty else { return }
        write(added, to: entry)
    }

    private func apply(_ result: SubscriptionSyncResult, to id: UUID, tracksBefore: [LibraryTrack], folder: DownloadFolder) {
        if let key = result.updatedEntry.artworkKey, !key.isEmpty { playlists.setCover(key, exists: true) }
        playlists.addReadySongs(result.newlyImportedTracks, replacing: result.replacedTrackIDs)
        playlists.setDownloads(nil, of: id)
        let entry = playlists.finishSync(of: id, with: result)
        playlists.endActivity(id)

        // A song replaced by a better version goes away, unless another playlist has it.
        let kept = Set((session.loaded?.cache.playlists ?? []).filter { $0.id != entry.playlistID }.flatMap(\.trackIDs))
        let replaced = Set(result.replacedTrackIDs).subtracting(kept)
        let files = tracksBefore.filter { replaced.contains($0.id) }.map { URL(fileURLWithPath: $0.path) }.filter(folder.contains)
        write(result.newlyImportedTracks, to: entry, order: result.playlistTrackIDs, removing: replaced)
        if !files.isEmpty { Task.detached(priority: .utility) { folder.trash(files) } }
    }

    /// Adds songs to the library and gives the playlist its order there. With `order`, the end of a
    /// sync: the title follows the service, and every song of the playlist becomes a favorite if asked.
    private func write(_ songs: [LibraryTrack], to entry: SubscriptionEntry, order: [UUID]? = nil, removing removed: Set<UUID> = []) {
        let linked = order ?? entry.tracks.compactMap(\.libraryTrackID)
        session.write("subscription") { cache in
            let known = Set(cache.tracks.map(\.id))
            cache.tracks += songs.filter { !known.contains($0.id) }
            if !removed.isEmpty { cache.tracks.removeAll { removed.contains($0.id) } }
            if let index = cache.playlists.firstIndex(where: { $0.id == entry.playlistID }) {
                if order != nil { cache.playlists[index].name = entry.title }
                cache.playlists[index].trackIDs = linked
            }
            if entry.syncFavorites == true { cache.favorite(order ?? songs.map(\.id)) }
        }
    }
}

extension PortableLibraryCache {
    mutating func favorite(_ ids: [UUID]) {
        let wanted = Set(ids)
        for index in tracks.indices where wanted.contains(tracks[index].id) { tracks[index].isFavorite = true }
    }
}
