import Foundation
import LibraryKit
import PluginKit

/// Pure lifecycle rules for creating, opening, matching URLs for, and deleting a `SubscriptionEntry`.
public enum SubscriptionLifecycle {
    public static let acceptedURLSchemes: Set<String> = ["http", "https", "spotify", "ytmusic"]
    public static let openRefreshInterval: TimeInterval = 15 * 60

    /// Cleaned-up source URL ready for matching against plug-ins or fetching.
    public struct ParsedSourceURL: Sendable, Equatable {
        public private(set) var trimmed: String
        public private(set) var normalized: String
        public private(set) var url: URL
    }

    /// Trims `rawURL`, defaults bare host/path inputs to `https://` while preserving `scheme:` URIs,
    /// and validates against `acceptedURLSchemes`.
    public static func parseSourceURL(_ rawURL: String) -> ParsedSourceURL? {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normalized = trimmed.contains("://") || trimmed.contains(":") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: normalized),
              let scheme = url.scheme?.lowercased(),
              acceptedURLSchemes.contains(scheme) else {
            return nil
        }
        return ParsedSourceURL(trimmed: trimmed, normalized: normalized, url: url)
    }

    /// Open-playlist trigger (`SUB-8`): refreshes only when not already syncing and either never
    /// synced or synced at least 15 minutes ago.
    public static func shouldRefreshOnOpen(
        _ entry: SubscriptionEntry,
        isSyncing: Bool,
        now: Date = Date()
    ) -> Bool {
        guard !isSyncing else { return false }
        guard let last = entry.lastSyncedAt else { return true }
        return now.timeIntervalSince(last) >= openRefreshInterval
    }

    /// Result of initializing a new `SubscriptionEntry` and linking any already-local library tracks.
    public struct CreatedSubscription: Sendable, Equatable {
        public private(set) var entry: SubscriptionEntry
        public private(set) var playlist: LibraryPlaylist
        public private(set) var initialTrackIDs: [UUID]

        public var hasMissingTracks: Bool {
            entry.tracks.contains { $0.libraryTrackID == nil }
        }
    }

    /// Builds initial `SubscribedTrackEntry` items and title, links any matching tracks from
    /// `existingTracks`, and produces the paired `LibraryPlaylist`.
    public static func makeSubscription(
        id: UUID = UUID(),
        playlistID: UUID = UUID(),
        sourcePluginID: String,
        sourceName: String,
        sourceURL: URL,
        fetched: PlaylistFetchResult,
        existingTracks: [LibraryTrack],
        downloadFolderPath: String?,
        syncFavorites: Bool = false,
        excludesUnofficialTracks: Bool? = nil,
        now: Date = Date()
    ) -> CreatedSubscription {
        var entries = fetched.tracks.enumerated().map { idx, ref in
            SubscribedTrackEntry(
                key: SubscribedTrackEntry.makeKey(for: ref, position: idx),
                trackRef: ref,
                position: idx,
                status: .pending
            )
        }
        let title = fetched.playlist.title.isEmpty ? "Subscribed Playlist" : fetched.playlist.title

        let matcher = LibraryTrackMatcher(tracks: existingTracks, downloadFolderPath: downloadFolderPath)
        var initialTrackIDs: [UUID] = []
        for idx in entries.indices {
            if let matched = matcher.match(for: entries[idx].trackRef, linkedTrackID: nil) {
                entries[idx].libraryTrackID = matched.id
                entries[idx].status = .available
                initialTrackIDs.append(matched.id)
            }
        }

        var entry = SubscriptionEntry(
            id: id,
            playlistID: playlistID,
            sourcePluginID: sourcePluginID,
            sourceName: sourceName,
            sourceURL: sourceURL.absoluteString,
            sourcePlaylistID: fetched.playlist.sourceID,
            title: title,
            owner: fetched.playlist.owner,
            description: fetched.playlist.description,
            artworkURL: fetched.playlist.artworkURL,
            revision: fetched.playlist.revision,
            lastSyncedAt: now,
            lastError: nil,
            dateAdded: now,
            syncFavorites: syncFavorites ? true : nil,
            tracks: entries
        )
        entry.ownerURL = fetched.playlist.ownerURL
        entry.excludesUnofficialTracks = excludesUnofficialTracks

        var playlist = LibraryPlaylist(
            id: playlistID,
            name: entry.title,
            trackIDs: initialTrackIDs,
            syncEnabled: true,
            dateCreated: now,
            isFolder: false,
            parentID: nil,
            subscriptionID: id
        )
        playlist.unlistedTrackIDs = entry.unlistedTrackIDs

        return CreatedSubscription(
            entry: entry,
            playlist: playlist,
            initialTrackIDs: initialTrackIDs
        )
    }

    /// Tracks and files eligible for deletion when unsubscribing with "Remove Everything" (`SUB-16`).
    public struct UnsubscribeDeletionPlan: Sendable, Equatable {
        public private(set) var playbackTrackIDs: Set<UUID>
        public private(set) var libraryTrackIDsToRemove: Set<UUID>
        public private(set) var fileURLsToTrash: [URL]
    }

    /// Computes which tracks "remove everything" may remove: excludes tracks referenced by any
    /// other manual or subscribed playlist, and only trashes files inside `downloadFolder`.
    public static func planRemoveEverything(
        for subscription: SubscriptionEntry,
        allPlaylists: [LibraryPlaylist],
        allTracks: [LibraryTrack],
        downloadFolder: URL?
    ) -> UnsubscribeDeletionPlan {
        let playlistID = subscription.playlistID
        let otherReferencedIDs = Set(
            allPlaylists
                .filter { $0.id != playlistID }
                .flatMap(\.trackIDs)
        )
        let candidateTrackIDs = Set(subscription.tracks.compactMap(\.libraryTrackID)).subtracting(otherReferencedIDs)

        let downloadPrefix: String? = downloadFolder.map {
            let path = $0.standardizedFileURL.path
            return path.hasSuffix("/") ? path : path + "/"
        }
        let tracksToTrash = allTracks.filter { track in
            guard candidateTrackIDs.contains(track.id), let downloadPrefix else { return false }
            return URL(fileURLWithPath: track.path).standardizedFileURL.path.hasPrefix(downloadPrefix)
        }

        return UnsubscribeDeletionPlan(
            playbackTrackIDs: candidateTrackIDs,
            libraryTrackIDsToRemove: Set(tracksToTrash.map(\.id)),
            fileURLsToTrash: tracksToTrash.map { URL(fileURLWithPath: $0.path) }
        )
    }
}
