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
        /// The user asked for every song that is missing, even those they had stopped.
        case download
        /// One song only, by its key.
        case song(String)
    }

    var onMusicSourceAdded: (PortableLibraryStore) -> Void = { _ in }

    private let playlists: SubscribedPlaylists
    private let services: any OnlineServices
    private let session: LibrarySession
    private var engine: SubscriptionEngine?
    private var running: [UUID: Run] = [:]
    private var launch: Task<Void, Never>?
    /// Playlists whose songs still have to be told official or not, and the questions under way.
    private var awaitingAuthenticity: Set<UUID> = []
    private var backfills: [UUID: Task<Void, Never>] = [:]

    /// A sync under way, and the songs it downloads.
    private final class Run {
        let downloads = SubscriptionDownloads()
        var task: Task<Void, Never>?
    }

    init(playlists: SubscribedPlaylists, services: any OnlineServices, session: LibrarySession) {
        self.playlists = playlists
        self.services = services
        self.session = session
        playlists.onIdle = { [weak self] in self?.backfillIfIdle($0) }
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
                if running[id] == nil { await start(id, .automatic).value }
            }
        }
    }

    /// Starts over when this playlist was already syncing.
    @discardableResult
    func start(_ id: UUID, _ reason: Reason) -> Task<Void, Never> {
        let previous = running[id], run = Run()
        previous?.task?.cancel()
        let task = Task(priority: .utility) {
            // What the one before found is kept first.
            await previous?.task?.value
            if !Task.isCancelled { await sync(id, reason, run.downloads) }
            if running[id] === run { running[id] = nil }
        }
        run.task = task
        running[id] = run
        return task
    }

    /// Stops reading and downloading this playlist, for good when it is about to go.
    func stop(_ id: UUID, forGood: Bool = false) {
        // Once songs are downloading, the sync ends by itself and remembers which ones were stopped.
        if !forGood, let run = running[id], run.downloads.stopAll() { return }
        running[id]?.task?.cancel()
        playlists.endAllActivity(id)
    }

    /// Downloads one song, next to those already downloading.
    func download(_ key: String, of id: UUID) {
        if running[id]?.downloads.request(key) != true { start(id, .song(key)) }
        playlists.setState(.waiting, of: key, in: id)
    }

    func stopDownload(_ key: String, of id: UUID) {
        guard let run = running[id] else { return }
        run.downloads.stop(key)
        playlists.setState(.notDownloaded, of: key, in: id)
    }

    /// Every missing song. Those already downloading go on.
    func downloadAll(of id: UUID) {
        guard let run = running[id] else { start(id, .download); return }
        let missing = playlists[id]?.tracks.filter { $0.libraryTrackID == nil }.map(\.key) ?? []
        if !missing.allSatisfy(run.downloads.request) { start(id, .download) }
    }

    /// Stops everything and waits for it.
    func finish() async {
        launch?.cancel()
        awaitingAuthenticity = []
        let tasks = running.values.compactMap(\.task) + backfills.values
        for task in tasks { task.cancel() }
        for task in tasks { await task.value }
        running = [:]
        backfills = [:]
    }

    // MARK: Official or not

    /// Asks the service which songs are official, downloading nothing: now, or once nothing else
    /// happens to the playlist (what is under way would save the songs as they were).
    func backfillAuthenticity(of id: UUID) {
        awaitingAuthenticity.insert(id)
        backfillIfIdle(id)
    }

    private func backfillIfIdle(_ id: UUID) {
        guard awaitingAuthenticity.contains(id), backfills[id] == nil else { return }
        guard let entry = playlists[id], entry.excludesUnofficialTracks == true,
              entry.tracks.contains(where: { $0.trackRef.authenticity == nil }) else {
            awaitingAuthenticity.remove(id)
            return
        }
        guard !playlists.isSyncing(entry.playlistID.uuidString) else { return }
        backfills[id] = Task(priority: .utility) {
            var fetched: PlaylistFetchResult?
            if let service = services.service(entry.sourcePluginID), let url = URL(string: entry.sourceURL) {
                fetched = try? await services.signedIn(to: entry.sourcePluginID, forPlaylist: entry.sourcePlaylistID) {
                    try await service.fetch(url: url)
                }
            }
            // A stopped sync may still be ending.
            await running[id]?.task?.value
            backfills[id] = nil
            // Without an answer, the next sync of the playlist learns it.
            guard let fetched, !Task.isCancelled else { awaitingAuthenticity.remove(id); return }
            // Busy again: asked once more when that ends.
            guard !playlists.isSyncing(entry.playlistID.uuidString) else { return }
            awaitingAuthenticity.remove(id)
            if let updated = playlists.update(id, { $0.learnAuthenticity(from: fetched.tracks) }) { writeUnlisted(of: updated) }
        }
    }

    /// Lists or unlists the playlist's songs as its subscription now says.
    func writeUnlisted(of entry: SubscriptionEntry) {
        let unlisted = entry.unlistedTrackIDs
        session.write("subscription") { cache in
            if let index = cache.playlists.firstIndex(where: { $0.id == entry.playlistID }) {
                cache.playlists[index].unlistedTrackIDs = unlisted
            }
        }
    }

    // MARK: One sync

    private func sync(_ id: UUID, _ reason: Reason, _ downloads: SubscriptionDownloads) async {
        guard let store = playlists.store, let entry = playlists[id], let engine = readyEngine() else { return }
        let folder = DownloadFolder(for: store)
        if folder.isFallback { playlists.setDownloadNotice("Custom download folder unavailable — using iPod storage.") }
        addAsMusicSource(folder, of: store)

        playlists.beginActivity(id)
        let before = await songs(in: folder)
        var retry = true, upgrade = false, includesStopped = false, song: String?
        switch reason {
        case .automatic: retry = false
        case .subscribed: break
        case .refresh: upgrade = true
        case .download: includesStopped = true
        case .song(let key): song = key
        }
        await engine.setSimultaneousDownloads(services.simultaneousDownloads)
        let result = await engine.sync(
            subscription: entry,
            existingTracks: before,
            downloadFolder: folder.url,
            artworkDir: store.artwork,
            qualityPolicy: services.downloadQuality,
            retryFailedCooldownOverride: retry,
            attemptQualityUpgrades: upgrade,
            singleTrackKey: song,
            includeStopped: includesStopped,
            downloads: downloads,
            onTrackReady: { [weak self] in await self?.songReady($1, replacing: $2, items: $0, of: id) },
            onCheckpointSave: { [weak self] in await self?.checkpoint($0, added: $1, of: id) },
            onProgress: { [weak self] in await self?.playlists.show($0) }
        )
        apply(result, to: id, tracksBefore: before, folder: folder)
    }

    /// The number of songs downloading at once changed in Settings.
    func applySimultaneousDownloads() {
        guard let engine else { return }
        Task { await engine.setSimultaneousDownloads(services.simultaneousDownloads) }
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

    private func songReady(_ song: LibraryTrack, replacing replaced: UUID?, items: [SubscribedTrackEntry], of id: UUID) {
        playlists.addReadySongs([song], replacing: [replaced].compactMap { $0 })
        guard let entry = playlists.update(id, { $0.tracks = items }) else { return }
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

        let candidateIDs = Set(result.replacedTrackIDs)
        let linked = result.playlistTrackIDs
        let songs = result.newlyImportedTracks
        SubscriptionFinalization.writeAndTrashUnreferenced(
            session: session,
            folder: folder,
            candidateIDs: candidateIDs,
            candidateTracks: tracksBefore
        ) { cache in
            Self.applySync(songs, to: entry, order: linked, in: &cache)
        }
    }

    /// Adds songs to the library and gives the playlist its order there. With `order`, the end of a
    /// sync: the title follows the service, and every song of the playlist becomes a favorite if asked.
    private func write(_ songs: [LibraryTrack], to entry: SubscriptionEntry) {
        let linked = entry.tracks.compactMap(\.libraryTrackID)
        session.write("subscription") { cache in
            Self.applySync(songs, to: entry, order: linked, updateTitle: false, in: &cache)
        }
    }

    private nonisolated static func applySync(
        _ songs: [LibraryTrack],
        to entry: SubscriptionEntry,
        order linked: [UUID],
        updateTitle: Bool = true,
        in cache: inout PortableLibraryCache
    ) {
        let known = Set(cache.tracks.map(\.id))
        cache.tracks += songs.filter { !known.contains($0.id) }
        if let index = cache.playlists.firstIndex(where: { $0.id == entry.playlistID }) {
            if updateTitle { cache.playlists[index].name = entry.title }
            cache.playlists[index].trackIDs = linked
            cache.playlists[index].unlistedTrackIDs = entry.unlistedTrackIDs
        }
        if entry.syncFavorites == true { cache.favorite(updateTitle ? linked : songs.map(\.id)) }
    }
}

extension PortableLibraryCache {
    mutating func favorite(_ ids: [UUID]) {
        let wanted = Set(ids)
        for index in tracks.indices where wanted.contains(tracks[index].id) { tracks[index].isFavorite = true }
    }
}
