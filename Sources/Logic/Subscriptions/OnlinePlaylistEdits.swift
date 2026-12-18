import Foundation
import LibraryKit
import MediaKit
import PluginKit
import SubscriptionKit

/// The user's changes to a subscribed playlist: kept here at once, then sent to its service. When
/// the service refuses, the change stays here and the playlist says why.
@MainActor
public final class OnlinePlaylistEdits {
    /// The service refused a cover until the user does something on its site: what to tell them.
    public private(set) var coverRefusal: PluginServiceNotice?

    private let playlists: SubscribedPlaylists
    private let services: any OnlineServices
    private let session: LibrarySession

    init(playlists: SubscribedPlaylists, services: any OnlineServices, session: LibrarySession) {
        self.playlists = playlists
        self.services = services
        self.session = session
    }

    public func dismissCoverRefusal() {
        coverRefusal = nil
        playlists.announce()
    }

    // MARK: Edits

    func rename(_ playlistID: String, to name: String) {
        guard let entry = playlists[playlistID], let plan = SubscriptionPlaylistEdits.rename(entry, to: name) else { return }
        let title = plan.entry.title
        playlists.recentEdits.setTitle(title, for: entry.id)
        playlists.update(entry.id) { $0 = plan.entry }
        updateLibrary(entry) { $0.name = title }
        send(entry, Wording(kept: "Renamed locally", signInTo: "rename playlists"), then: .refresh(title: title)) {
            try await $0.renamePlaylist(request: plan.request)
        }
    }

    /// Only playlists the user owns accept it.
    public func setDescription(_ text: String, of playlistID: String) {
        guard let entry = playlists[playlistID], let plan = SubscriptionPlaylistEdits.setDescription(entry, to: text) else { return }
        playlists.update(entry.id) { $0 = plan.entry }
        send(entry, Wording(kept: "Description changed locally", signInTo: "edit playlist descriptions"), then: .markSynced) {
            try await $0.setPlaylistDescription(request: plan.request)
        }
    }

    /// `rowIDs` land before `row` of the displayed order.
    func move(_ rowIDs: [String], to row: Int, in playlistID: String) {
        guard let entry = playlists[playlistID],
              let plan = SubscriptionPlaylistEdits.reorder(entry, movedIDs: rowIDs, toTargetRow: row) else { return }
        keepSongs(of: plan.entry)
        run(entry.id) { [self] in
            let request = await withItemUIDs(plan, of: entry).request
            await attempt(entry, Wording(kept: "Order changed manually (local only)", signInTo: "reorder tracks"), then: .refresh()) {
                try await $0.reorderPlaylist(request: request)
            }
        }
    }

    func remove(_ rowIDs: [String], from playlistID: String) {
        guard let entry = playlists[playlistID], let plan = SubscriptionPlaylistEdits.remove(rowIDs, from: entry) else { return }
        keepSongs(of: plan.entry)
        guard let request = plan.request else { return }
        send(entry, Wording(kept: "Removed locally", signInTo: "remove tracks"), then: plan.hasRemainingDuplicate ? .refresh() : .markSynced) {
            try await $0.removeTracksFromPlaylist(request: request)
        }
    }

    /// The service looks for these songs; only those it finds are added, so nothing changes before it answers.
    func add(_ trackIDs: [String], to playlistID: String) {
        guard let entry = playlists[playlistID],
              let plan = SubscriptionPlaylistEdits.prepareAdd(trackIDs: trackIDs, from: session.loaded?.cache.tracks ?? [], to: entry) else { return }
        run(entry.id) { [self] in
            guard let service = services.service(entry.sourcePluginID) else {
                return fail(entry, SubscriptionFailureMessages.addMissingRuntimeMessage(pluginID: entry.sourcePluginID, serviceName: entry.sourceName))
            }
            do {
                let found = try await services.signedIn(to: entry.sourcePluginID, forPlaylist: entry.sourcePlaylistID) {
                    try await service.addTracksToPlaylist(request: plan.request)
                }
                guard let current = playlists[entry.id] else { return }
                let availableIDs = Set((session.loaded?.cache.tracks ?? []).map(\.id))
                let outcome = SubscriptionPlaylistEdits.applyAdded(found, from: plan, to: current, availableTrackIDs: availableIDs)
                playlists.addReadySongs(outcome.appendedTracks)
                playlists.update(entry.id, songs: .reset) { $0 = outcome.entry }
                let added = outcome.appendedTracks.map(\.id)
                updateLibraryAddingValidTracks(added, to: entry)
                await refresh(entry.id, from: service)
            } catch {
                fail(entry, SubscriptionFailureMessages.addFailureMessage(for: error, serviceName: entry.sourceName))
            }
        }
    }

    public func setCover(_ image: URL, of playlistID: String) {
        guard let entry = playlists[playlistID], let folder = playlists.store?.artwork else { return }
        let previous = entry.artworkKey
        run(entry.id) { [self] in
            guard let cover = await Self.prepareCover(image, in: folder, replacing: previous) else {
                return fail(entry, "Could not encode the selected cover image as JPEG.")
            }
            playlists.setCover(cover.key, exists: true)
            if let previous, Self.isOwnCover(previous) { playlists.setCover(previous, exists: false) }
            playlists.recentEdits.setCoverKey(cover.key, for: entry.id)
            playlists.update(entry.id) { $0.artworkKey = cover.key }

            let request = PlaylistArtworkRequest(playlistID: entry.sourcePlaylistID, jpegData: cover.jpeg)
            let failure = await attempt(entry, Wording(kept: "Cover updated locally", signInTo: "update covers"), then: .refresh(cover: cover.key)) {
                try await $0.setPlaylistArtwork(request: request)
            }
            let notice = services.plugin(entry.sourcePluginID)?.manifest?.playlistFeatures?.artworkVerificationNotice
            if let failure, let notice, notice.matches(errorMessage: failure.localizedDescription) {
                playlists.setCover(cover.key, exists: false)
                playlists.recentEdits.clearCoverKey(for: entry.id)
                try? FileManager.default.removeItem(at: folder.appendingPathComponent("\(cover.key).jpg"))
                coverRefusal = notice
                playlists.update(entry.id) {
                    $0.artworkKey = previous
                    $0.lastError = notice.message
                }
            }
        }
    }

    // MARK: Covers

    /// Chosen by the user, rather than shared with an album.
    private nonisolated static func isOwnCover(_ key: String) -> Bool { key.hasPrefix("subcover-") }

    /// Writes the cover as the service wants it, in place of the one chosen before.
    private nonisolated static func prepareCover(_ image: URL, in folder: URL, replacing previous: String?) async -> (key: String, jpeg: Data)? {
        await Task.detached(priority: .utility) {
            guard let jpeg = ImageLoading.spotifyCoverJPEG(from: image) else { return nil }
            let key = "subcover-\(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(16))"
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? jpeg.write(to: folder.appendingPathComponent("\(key).jpg"), options: .atomic)
            if let previous, isOwnCover(previous) {
                try? FileManager.default.removeItem(at: folder.appendingPathComponent("\(previous).jpg"))
            }
            return (key, jpeg)
        }.value
    }

    // MARK: Keeping the change here

    private func keepSongs(of entry: SubscriptionEntry) {
        playlists.update(entry.id, songs: .reset) { $0 = entry }
        let songs = entry.tracks.compactMap(\.libraryTrackID)
        updateLibrary(entry) { $0.trackIDs = songs }
    }

    private func updateLibrary(_ entry: SubscriptionEntry, _ change: @escaping @Sendable (inout LibraryPlaylist) -> Void) {
        let unlisted = (playlists[entry.id] ?? entry).unlistedTrackIDs
        session.write("subscription") { cache in
            if let index = cache.playlists.firstIndex(where: { $0.id == entry.playlistID }) {
                change(&cache.playlists[index])
                cache.playlists[index].unlistedTrackIDs = unlisted
            }
        }
    }

    private func updateLibraryAddingValidTracks(_ added: [UUID], to entry: SubscriptionEntry) {
        guard !added.isEmpty else { return }
        let unlisted = (playlists[entry.id] ?? entry).unlistedTrackIDs
        session.write("subscription", scope: .full, completion: { [weak self] result in
            guard case .success = result, let self,
                  let savedCache = self.session.loaded?.cache else { return }
            let savedPlaylistTrackIDs = Set(
                savedCache.playlists.first(where: { $0.id == entry.playlistID })?.trackIDs ?? []
            )
            let dropped = Set(added).subtracting(savedPlaylistTrackIDs)
            guard !dropped.isEmpty else { return }
            self.playlists.addReadySongs([], replacing: dropped)
            self.playlists.update(entry.id, songs: .reset) { current in
                for index in current.tracks.indices {
                    guard let id = current.tracks[index].libraryTrackID, dropped.contains(id) else { continue }
                    let existing = current.tracks[index]
                    current.tracks[index] = SubscribedTrackEntry(
                        key: existing.key, trackRef: existing.trackRef, position: existing.position,
                        libraryTrackID: nil, status: .pending, isYouTubeFallback: false
                    )
                }
            }
        }) { cache, _ in
            let addedSet = Set(added)
            let liveByID = Dictionary(
                cache.tracks.filter { addedSet.contains($0.id) }.map { ($0.id, $0) },
                uniquingKeysWith: { first, _ in first }
            )
            let valid = added.filter { id in
                guard let track = liveByID[id] else { return false }
                return FileManager.default.fileExists(atPath: track.path)
            }
            guard !valid.isEmpty,
                  let index = cache.playlists.firstIndex(where: { $0.id == entry.playlistID }) else { return }
            for id in valid where !cache.playlists[index].trackIDs.contains(id) {
                cache.playlists[index].trackIDs.append(id)
            }
            cache.playlists[index].unlistedTrackIDs = unlisted
        }
    }

    // MARK: Sending it

    /// What to say when the service refuses: what was kept here, and what signing in would allow.
    private struct Wording {
        var kept: String
        var signInTo: String
    }

    /// What follows once the service accepted.
    private enum Next {
        /// Nothing to learn from the service.
        case markSynced
        /// Read the playlist again. It can still answer with the old title or cover for a moment.
        case refresh(title: String? = nil, cover: String? = nil)
    }

    private typealias Request = (any OnlinePlaylistService) async throws -> Void

    private func send(_ entry: SubscriptionEntry, _ wording: Wording, then next: Next, _ request: @escaping Request) {
        run(entry.id) { [self] in await attempt(entry, wording, then: next, request) }
    }

    private func run(_ id: UUID, _ work: @escaping () async -> Void) {
        playlists.beginActivity(id)
        Task(priority: .utility) {
            await work()
            playlists.endActivity(id)
        }
    }

    /// Returns why the service refused, after saying it on the playlist.
    @discardableResult
    private func attempt(_ entry: SubscriptionEntry, _ wording: Wording, then next: Next, _ request: Request) async -> Error? {
        let pluginID = entry.sourcePluginID
        guard let service = services.service(pluginID) else {
            fail(entry, SubscriptionFailureMessages.missingRuntimeMessage(prefix: wording.kept, pluginID: pluginID))
            return nil
        }
        do {
            try await services.signedIn(to: pluginID, forPlaylist: entry.sourcePlaylistID) { try await request(service) }
        } catch {
            fail(entry, SubscriptionFailureMessages.mutationFailureMessage(
                for: error, prefix: wording.kept, serviceName: entry.sourceName, unauthAction: wording.signInTo))
            return error
        }
        if playlists[entry.id]?.lastError != nil { playlists.update(entry.id) { $0.lastError = nil } }
        switch next {
        case .markSynced: playlists.update(entry.id) { SubscriptionReconciliation.markLocalMutationSynced(&$0) }
        case .refresh(let title, let cover): await refresh(entry.id, from: service, title: title, cover: cover)
        }
        return nil
    }

    private func fail(_ entry: SubscriptionEntry, _ message: String) {
        playlists.update(entry.id) { $0.lastError = message }
    }

    /// Reads what the service made of an edit, such as the ids it gave to new songs.
    private func refresh(_ id: UUID, from service: any OnlinePlaylistService, title: String? = nil, cover: String? = nil) async {
        try? await Task.sleep(nanoseconds: 450_000_000)
        guard let entry = playlists[id], let url = URL(string: entry.sourceURL) else { return }
        let fetched = try? await service.fetch(url: url)
        let followsDescription = services.followsDescriptions(of: entry.sourcePluginID)
        playlists.update(id) {
            SubscriptionReconciliation.reconcileAfterMutation(
                &$0, fetched: fetched, followsDescription: followsDescription, expectedTitle: title, expectedArtworkKey: cover)
        }
    }

    /// Subscriptions made before items had ids learn them from the service the first time they are reordered.
    private func withItemUIDs(_ plan: SubscriptionPlaylistEdits.ReorderPlan, of entry: SubscriptionEntry) async -> SubscriptionPlaylistEdits.ReorderPlan {
        guard plan.needsUIDBackfill, let service = services.service(entry.sourcePluginID), let url = URL(string: entry.sourceURL),
              let fetched = try? await services.signedIn(to: entry.sourcePluginID, forPlaylist: entry.sourcePlaylistID, { try await service.fetch(url: url) })
        else { return plan }
        var plan = plan, current = playlists[entry.id]
        plan.backfillUIDs(from: fetched.tracks, into: &current)
        if let current { playlists.update(entry.id) { $0 = current } }
        return plan
    }
}
