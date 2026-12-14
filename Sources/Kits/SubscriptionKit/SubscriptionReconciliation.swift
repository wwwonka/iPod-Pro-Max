import Foundation
import PluginKit

/// Pure post-mutation reconciliation and remote-lag override handling for `SubscriptionEntry`.
public enum SubscriptionReconciliation {
    /// Deterministic SHA-256 revision over the playlist title and ordered remote track source IDs.
    public static func revision(title: String, trackIDs: [String]) -> String {
        let canonical = ([title] + trackIDs).joined(separator: "\n")
        return SHA256.hex(Data(canonical.utf8))
    }

    /// Updates `revision` and `lastSyncedAt` after a local-plus-upstream edit that skips refetching.
    public static func markLocalMutationSynced(_ entry: inout SubscriptionEntry, now: Date = Date()) {
        entry.revision = revision(title: entry.title, trackIDs: entry.tracks.map(\.trackRef.sourceID))
        entry.lastSyncedAt = now
    }

    /// Reconciles `entry` against a post-mutation remote fetch, assigning `remoteItemUID` values
    /// via per-sourceID FIFO queues and protecting expected local title/cover values against short
    /// remote propagation lag. When `fetched` is `nil`, only `lastSyncedAt` is updated.
    /// `followsDescription`: the service has editable descriptions, so its value wins, even when empty.
    public static func reconcileAfterMutation(
        _ entry: inout SubscriptionEntry,
        fetched: PlaylistFetchResult?,
        followsDescription: Bool,
        expectedTitle: String? = nil,
        expectedArtworkKey: String? = nil,
        now: Date = Date()
    ) {
        guard let fetched else {
            entry.lastSyncedAt = now
            return
        }

        var uidByTrackID: [String: [String]] = [:]
        for ref in fetched.tracks {
            if let uid = ref.remoteItemUID, !uid.isEmpty {
                uidByTrackID[ref.sourceID, default: []].append(uid)
            }
        }
        for i in entry.tracks.indices {
            let sid = entry.tracks[i].trackRef.sourceID
            if var list = uidByTrackID[sid], !list.isEmpty {
                entry.tracks[i].trackRef.remoteItemUID = list.removeFirst()
                uidByTrackID[sid] = list
            }
        }

        if let owner = fetched.playlist.owner, !owner.isEmpty {
            entry.owner = owner
        }
        if followsDescription {
            entry.description = fetched.playlist.description
        }
        if let ownerURL = fetched.playlist.ownerURL {
            entry.ownerURL = ownerURL
        }
        if let expectedTitle, !expectedTitle.isEmpty {
            entry.title = expectedTitle
        } else if !fetched.playlist.title.isEmpty {
            entry.title = fetched.playlist.title
        }
        if let expectedArtworkKey, !expectedArtworkKey.isEmpty {
            entry.artworkKey = expectedArtworkKey
        } else if let remoteArt = fetched.playlist.artworkURL {
            entry.artworkURL = remoteArt
        }

        entry.revision = revision(
            title: entry.title,
            trackIDs: entry.tracks.map(\.trackRef.sourceID)
        )
        entry.lastSyncedAt = now
    }
}

/// Short-lived local title and cover overrides used to shield confirmed edits from remote
/// GraphQL/API cache propagation delays during a subsequent sync.
public struct RemoteMetadataOverrides: Sendable {
    public static let defaultTTL: TimeInterval = 10

    private var titleOverrides: [UUID: (value: String, expiresAt: Date)] = [:]
    private var coverOverrides: [UUID: (key: String, expiresAt: Date)] = [:]

    public init() {}

    public mutating func setTitle(
        _ title: String,
        for subscriptionID: UUID,
        now: Date = Date(),
        ttl: TimeInterval = defaultTTL
    ) {
        titleOverrides[subscriptionID] = (title, now.addingTimeInterval(ttl))
    }

    public mutating func setCoverKey(
        _ key: String,
        for subscriptionID: UUID,
        now: Date = Date(),
        ttl: TimeInterval = defaultTTL
    ) {
        coverOverrides[subscriptionID] = (key, now.addingTimeInterval(ttl))
    }

    public mutating func clearCoverKey(for subscriptionID: UUID) {
        coverOverrides.removeValue(forKey: subscriptionID)
    }

    /// Applies active overrides (`now < expiresAt`) to `entry` and evicts expired ones.
    public mutating func applyActive(to entry: inout SubscriptionEntry, now: Date = Date()) {
        if let titleOverride = titleOverrides[entry.id], now < titleOverride.expiresAt {
            entry.title = titleOverride.value
        } else {
            titleOverrides.removeValue(forKey: entry.id)
        }
        if let coverOverride = coverOverrides[entry.id], now < coverOverride.expiresAt {
            entry.artworkKey = coverOverride.key
        } else {
            coverOverrides.removeValue(forKey: entry.id)
        }
    }
}
