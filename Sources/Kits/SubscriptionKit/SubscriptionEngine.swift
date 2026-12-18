import Foundation
import LibraryKit
import PluginKit

/// Progress snapshot batched roughly every 500 ms toward the UI (`SUB-9`, `AGENTS.md`).
public struct SubscriptionSyncProgress: Sendable {
    public private(set) var subscriptionID: UUID
    var title: String
    var sourceURL: String
    var sourcePluginID: String
    var sourceName: String
    var revision: String?
    public private(set) var artworkURL: URL?
    public private(set) var artworkKey: String?
    public private(set) var entries: [SubscribedTrackEntry]
    public private(set) var liveStates: [String: SubscribedTrackState]
    var addedTracks: [LibraryTrack]
    var isSyncing: Bool
    public private(set) var errorBanner: String?
    public private(set) var downloadStats: (active: Int, totalToDownload: Int)
}

public struct SubscriptionSyncResult: Sendable {
    public private(set) var updatedEntry: SubscriptionEntry
    public private(set) var playlistTrackIDs: [UUID]
    public private(set) var newlyImportedTracks: [LibraryTrack]
    public private(set) var replacedTrackIDs: [UUID] = []
    public private(set) var liveStates: [String: SubscribedTrackState]
    var errorBanner: String?
    var skippedDueToUnchangedRevision: Bool
}

/// Runs a complete or incremental playlist subscription sync cleanly off the main actor (`SUB-9`, `SUB-12`, `SUB-14`, `SUB-15`).
public actor SubscriptionEngine {
    private let host: any SubscriptionPluginHost
    private let scheduler: SubscriptionDownloadScheduler

    /// `simultaneousDownloads` counts the songs of all playlists together.
    public init(host: any SubscriptionPluginHost, simultaneousDownloads: Int = SubscriptionDownloads.defaultSimultaneousCount) {
        self.host = host
        scheduler = SubscriptionDownloadScheduler(host: host, simultaneousDownloads: simultaneousDownloads)
    }

    public func setSimultaneousDownloads(_ count: Int) async { await scheduler.setLimit(count) }

    /// Syncs one subscribed playlist end to end, returning updated entries, linked/new `LibraryTrack`s,
    /// and emitting grouped progress updates about every 500 ms. Songs the user stopped are left alone
    /// unless `includeStopped`; `downloads` asks for songs or stops them meanwhile.
    public func sync(
        subscription: SubscriptionEntry,
        existingTracks: [LibraryTrack],
        downloadFolder: URL,
        artworkDir: URL,
        qualityPolicy: QualityPolicy,
        retryFailedCooldownOverride: Bool = false,
        attemptQualityUpgrades: Bool = false,
        singleTrackKey: String? = nil,
        includeStopped: Bool = false,
        downloads: SubscriptionDownloads = SubscriptionDownloads(),
        onTrackReady: @escaping @Sendable ([SubscribedTrackEntry], LibraryTrack, UUID?) async -> Void = { _, _, _ in },
        onCheckpointSave: @escaping @Sendable ([SubscribedTrackEntry], [LibraryTrack]) async -> Void = { _, _ in },
        onProgress: @escaping @Sendable (SubscriptionSyncProgress) async -> Void = { _ in }
    ) async -> SubscriptionSyncResult {
        defer { downloads.close() }
        var entry = subscription
        let now = Date()
        let artworkCache = AlbumArtworkCache(artworkDir: artworkDir)


        let fetched: PlaylistFetchResult?
        do {
            fetched = singleTrackKey == nil
                ? try await host.fetchPlaylist(pluginID: entry.sourcePluginID, url: entry.sourceURL)
                : nil
        } catch {
            entry.lastError = (error as? PluginError).map {
                SubscriptionFailureMessages.syncFetchFailureMessage(for: $0, serviceName: entry.sourceName)
            } ?? error.localizedDescription
            return result(for: entry)
        }
        if let fetched {
            let manifest = await host.playlistManifest(pluginID: entry.sourcePluginID)
            apply(fetched.playlist, manifest: manifest, to: &entry)
            // Songs already here learn it too, even when the playlist itself hasn't changed.
            backfillAuthenticity(from: fetched.tracks, to: &entry)
        }
        await cacheCover(for: &entry, artworkDir: artworkDir, cache: artworkCache)

        let existingByID = Dictionary(existingTracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let audioResolvers = await host.orderedResolvers(includeYouTubeFallback: qualityPolicy.acceptYouTubeFallback)
        let resolvers = SubscriptionResolvers(
            audio: audioResolvers, withYouTubeFallback: await host.orderedResolvers(includeYouTubeFallback: true)
        )
        if let revision = fetched?.playlist.revision, !revision.isEmpty, revision == entry.revision,
           SubscriptionPlan.canKeepRevision(
                items: entry.tracks, qualityPolicy: qualityPolicy, now: now, forceRetry: retryFailedCooldownOverride,
                considerUpgrades: attemptQualityUpgrades && !resolvers.forUpgrades.isEmpty,
                localFile: { id in
                    guard let track = existingByID[id], FileManager.default.fileExists(atPath: track.path) else { return nil }
                    return track
                }
           ) {
            entry.lastSyncedAt = now
            entry.lastError = nil
            return result(for: entry, unchanged: true)
        }

        if let fetched { entry.revision = fetched.playlist.revision }
        let matcher = LibraryTrackMatcher(tracks: existingTracks, downloadFolderPath: downloadFolder.path)
        let plan = SubscriptionPlan(
            previous: entry.tracks, remote: fetched?.tracks, matcher: matcher, existingByID: existingByID,
            resolvers: resolvers, qualityPolicy: qualityPolicy, now: now, retryFailed: retryFailedCooldownOverride,
            attemptUpgrades: attemptQualityUpgrades, singleTrackKey: singleTrackKey, includeStopped: includeStopped,
            isAsked: downloads.isAsked, isStopped: { downloads.isStopped($0) }
        )
        if plan.hasNoDownloadSource {
            entry.tracks = plan.items
            entry.lastSyncedAt = now
            entry.lastError = nil
            return result(for: entry, liveStates: plan.liveStates)
        }

        let progressEntry = entry
        let final = await scheduler.run(
            plan: plan, resolvers: resolvers, downloads: downloads, qualityPolicy: qualityPolicy,
            serviceName: entry.sourceName, downloadFolder: downloadFolder, artworkDir: artworkDir,
            artworkCache: artworkCache, onTrackReady: onTrackReady, onCheckpoint: onCheckpointSave
        ) { snapshot in
            await onProgress(SubscriptionSyncProgress(
                subscriptionID: progressEntry.id, title: progressEntry.title, sourceURL: progressEntry.sourceURL,
                sourcePluginID: progressEntry.sourcePluginID, sourceName: progressEntry.sourceName,
                revision: progressEntry.revision, artworkURL: progressEntry.artworkURL, artworkKey: progressEntry.artworkKey,
                entries: snapshot.items, liveStates: snapshot.liveStates, addedTracks: snapshot.addedTracks,
                isSyncing: true, errorBanner: snapshot.errorBanner,
                downloadStats: (snapshot.completedDownloads, snapshot.totalToDownload)
            ))
        }
        entry.tracks = final.items
        entry.lastSyncedAt = Date()
        entry.lastError = final.errorBanner
        return result(for: entry, liveStates: final.liveStates, added: final.addedTracks, replaced: final.replacedTrackIDs)
    }

    private func apply(_ playlist: Playlist, manifest: PluginManifest?, to entry: inout SubscriptionEntry) {
        if !playlist.title.isEmpty { entry.title = playlist.title }
        entry.owner = playlist.owner ?? entry.owner
        entry.description = entry.hasDescription(manifest: manifest) ? playlist.description : (playlist.description ?? entry.description)
        entry.ownerURL = playlist.ownerURL ?? entry.ownerURL
        if !playlist.sourceID.isEmpty { entry.sourcePlaylistID = playlist.sourceID }
        if let artURL = playlist.artworkURL, entry.artworkURL != artURL {
            entry.artworkURL = artURL
            entry.artworkKey = nil
        }
    }

    private func backfillAuthenticity(from refs: [TrackRef], to entry: inout SubscriptionEntry) {
        let known = Dictionary(refs.compactMap { ref in ref.authenticity.map { (ref.sourceID, $0) } },
                               uniquingKeysWith: { first, _ in first })
        for index in entry.tracks.indices {
            let id = entry.tracks[index].trackRef.sourceID
            if !id.isEmpty, let authenticity = known[id] { entry.tracks[index].trackRef.authenticity = authenticity }
        }
    }

    private func cacheCover(for entry: inout SubscriptionEntry, artworkDir: URL, cache: AlbumArtworkCache) async {
        guard let coverURL = entry.artworkURL else { return }
        if let key = entry.artworkKey, !key.isEmpty,
           FileManager.default.fileExists(atPath: artworkDir.appendingPathComponent("\(key).jpg").path) { return }
        if let cover = await cache.jpegData(for: coverURL, artworkDir: artworkDir) { entry.artworkKey = cover.key }
    }

    private func result(
        for entry: SubscriptionEntry, liveStates: [String: SubscribedTrackState]? = nil,
        added: [LibraryTrack] = [], replaced: [UUID] = [], unchanged: Bool = false
    ) -> SubscriptionSyncResult {
        SubscriptionSyncResult(
            updatedEntry: entry, playlistTrackIDs: entry.tracks.compactMap(\.libraryTrackID),
            newlyImportedTracks: added, replacedTrackIDs: replaced,
            liveStates: liveStates ?? SubscribedTrackEntry.liveStates(for: entry.tracks, noDownloadSource: false),
            errorBanner: entry.lastError, skippedDueToUnchangedRevision: unchanged
        )
    }
}
