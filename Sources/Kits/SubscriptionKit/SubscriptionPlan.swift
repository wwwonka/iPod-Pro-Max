import Foundation
import LibraryKit
import PluginKit

struct SubscriptionResolvers: Sendable {
    let audio: [String]
    let video: [String]
    let forUpgrades: [String]

    init(audio: [String], withYouTubeFallback: [String]) {
        self.audio = audio
        video = withYouTubeFallback.filter { $0 == "yt-dlp" }
        forUpgrades = audio.filter { $0 != "yt-dlp" }
    }

    func forTrack(_ ref: TrackRef) -> [String] { ref.isVideo == true ? video : audio }
}

/// Reconciles the playlist with local matches and selects missing tracks and upgrades.
/// File availability and user download controls are supplied by the caller.
struct SubscriptionPlan: Sendable {
    struct Upgrade: Sendable {
        let index: Int
        let localTrack: LibraryTrack
    }

    let items: [SubscribedTrackEntry]
    let downloadKeys: [String]
    let upgrades: [Upgrade]
    let liveStates: [String: SubscribedTrackState]
    let hasNoDownloadSource: Bool

    static func canKeepRevision(
        items: [SubscribedTrackEntry],
        qualityPolicy: QualityPolicy,
        now: Date,
        forceRetry: Bool,
        considerUpgrades: Bool,
        localFile: (UUID) -> LibraryTrack?
    ) -> Bool {
        items.allSatisfy { item in
            if item.status == .available {
                guard let id = item.libraryTrackID, let track = localFile(id) else { return false }
                return !considerUpgrades || !canUpgrade(item, track: track, policy: qualityPolicy)
            }
            return !shouldRetry(item: item, now: now, forceRetry: forceRetry)
        }
    }

    init(
        previous: [SubscribedTrackEntry], remote: [TrackRef]?, matcher: LibraryTrackMatcher,
        existingByID: [UUID: LibraryTrack], resolvers: SubscriptionResolvers,
        qualityPolicy: QualityPolicy, now: Date, retryFailed: Bool, attemptUpgrades: Bool,
        singleTrackKey: String?, includeStopped: Bool, isAsked: (String) -> Bool, isStopped: (String) -> Bool
    ) {
        var updated = Self.reconcile(previous: previous, remote: remote, matcher: matcher)
        let targets = updated.indices.filter { idx in
            let item = updated[idx]
            if let singleTrackKey, item.key != singleTrackKey { return false }
            guard item.libraryTrackID == nil else { return false }
            if isAsked(item.key) { return true }
            if isStopped(item.key) { return false }
            if item.isStopped == true, !includeStopped, singleTrackKey == nil { return false }
            return Self.shouldRetry(item: item, now: now, forceRetry: retryFailed || singleTrackKey != nil)
        }
        for idx in targets { updated[idx].isStopped = nil }
        for idx in updated.indices where updated[idx].libraryTrackID == nil && isStopped(updated[idx].key) {
            updated[idx].isStopped = true
        }

        if attemptUpgrades && singleTrackKey == nil && !resolvers.forUpgrades.isEmpty {
            let requestedKeys = Set(targets.map { updated[$0].key })
            upgrades = updated.indices.compactMap { idx in
                let item = updated[idx]
                guard !requestedKeys.contains(item.key), let id = item.libraryTrackID,
                      let localTrack = existingByID[id], Self.canUpgrade(item, track: localTrack, policy: qualityPolicy)
                else { return nil }
                return Upgrade(index: idx, localTrack: localTrack)
            }
        } else {
            upgrades = []
        }

        items = updated
        downloadKeys = targets.compactMap { idx in
            let item = updated[idx]
            return resolvers.forTrack(item.trackRef).isEmpty ? nil : item.key
        }
        hasNoDownloadSource = !targets.isEmpty && downloadKeys.isEmpty && upgrades.isEmpty
        var states = SubscribedTrackEntry.liveStates(for: updated, noDownloadSource: hasNoDownloadSource)
        for idx in targets {
            let item = updated[idx]
            states[item.key] = resolvers.forTrack(item.trackRef).isEmpty ? .noDownloadSource : .waiting
        }
        liveStates = states
    }

    private static func reconcile(
        previous: [SubscribedTrackEntry], remote: [TrackRef]?, matcher: LibraryTrackMatcher
    ) -> [SubscribedTrackEntry] {
        var items = previous
        if let remote {
            let oldByKey = Dictionary(previous.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
            var seenKeys = Set<String>()
            items = remote.enumerated().map { index, ref in
                var key = SubscribedTrackEntry.makeKey(for: ref, position: index)
                if !seenKeys.insert(key).inserted {
                    key = "\(key)#\(index)"
                    seenKeys.insert(key)
                }
                var item = oldByKey[key] ?? SubscribedTrackEntry(key: key, trackRef: ref, position: index)
                item.trackRef = ref
                item.position = index
                return item
            }
        }

        for idx in items.indices {
            if let matched = matcher.match(for: items[idx].trackRef, linkedTrackID: items[idx].libraryTrackID) {
                items[idx].libraryTrackID = matched.id
                items[idx].status = .available
                items[idx].lastFailureReason = nil
            } else if items[idx].status == .available {
                items[idx].libraryTrackID = nil
                items[idx].status = .pending
            }
        }
        return items
    }

    private static func canUpgrade(_ item: SubscribedTrackEntry, track: LibraryTrack, policy: QualityPolicy) -> Bool {
        guard item.status == .available, item.trackRef.isVideo != true,
              !TrackTextNormalizer.hasVideoVersionQualifier(title: item.trackRef.title, album: item.trackRef.album)
        else { return false }
        return CandidateScorer.canSeekUpgrade(
            localExtension: track.fileExtension, localBitrateKbps: track.bitrate, localIsLossless: track.isLossless,
            wasYouTubeFallback: item.isYouTubeFallback, policy: policy, hasNonYouTubeResolvers: true
        )
    }

    private static func shouldRetry(item: SubscribedTrackEntry, now: Date, forceRetry: Bool) -> Bool {
        if item.libraryTrackID != nil && item.status == .available { return false }
        if forceRetry { return true }
        guard item.status == .failed || item.status == .notFound, let lastFail = item.lastFailureAt else { return true }
        return now.timeIntervalSince(lastFail) >= 24 * 3600
    }
}
