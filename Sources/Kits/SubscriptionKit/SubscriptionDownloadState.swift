import Foundation
import LibraryKit
import PluginKit

final class SubscriptionDownloadState: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [SubscribedTrackEntry]
    private var liveStates: [String: SubscribedTrackState]
    private var addedTracks: [LibraryTrack] = []
    private var replacedTrackIDs: [UUID] = []
    private var completedCount = 0
    private var failureCheckpointCounter = 0
    private var totalToDownload: Int
    private var ytdlpRateLimited = false
    private var diskFullMessage: String?

    init(items: [SubscribedTrackEntry], liveStates: [String: SubscribedTrackState], totalToDownload: Int) {
        self.items = items
        self.liveStates = liveStates
        self.totalToDownload = totalToDownload
    }

    var isDiskFullPaused: Bool {
        lock.lock(); defer { lock.unlock() }
        return diskFullMessage != nil
    }

    var isYTDLPRateLimited: Bool {
        lock.lock(); defer { lock.unlock() }
        return ytdlpRateLimited
    }

    func markYTDLPRateLimited() {
        lock.lock(); ytdlpRateLimited = true; lock.unlock()
    }

    func markDiskFull(_ msg: String) {
        lock.lock(); diskFullMessage = msg; lock.unlock()
    }

    func setState(for key: String, state: SubscribedTrackState) {
        lock.lock()
        liveStates[key] = state
        lock.unlock()
    }

    /// Ignored once the song is done: a late report must not bring its progress back.
    func setProgress(_ fraction: Double, of key: String) {
        lock.withLock {
            guard case .downloading(let resolver, _) = liveStates[key] else { return }
            liveStates[key] = .downloading(resolver: resolver, progress: fraction)
        }
    }

    /// One that wasn't waiting was asked for during the sync, and adds to the total.
    func begin(index: Int) {
        lock.withLock {
            items[index].isStopped = nil
            if liveStates[items[index].key] != .waiting { totalToDownload += 1 }
            liveStates[items[index].key] = .waiting
        }
    }

    /// The end of a song's turn. One that neither arrived nor failed was interrupted.
    func end(index: Int, wasStopped: Bool) {
        lock.withLock {
            let key = items[index].key
            guard liveStates[key]?.isUnderWay == true else { return }
            if wasStopped { items[index].isStopped = true }
            totalToDownload -= 1
            liveStates[key] = .notDownloaded
        }
    }

    /// Nothing is under way any more: what is left is simply not here.
    func settle() {
        lock.withLock {
            for item in items where liveStates[item.key]?.isUnderWay == true {
                liveStates[item.key] = item.status == .available ? .available(isYouTubeFallback: item.isYouTubeFallback) : .notDownloaded
            }
        }
    }

    func markDownloaded(index: Int, track: LibraryTrack, isYouTubeFallback: Bool, replacing trackID: UUID?) {
        lock.lock()
        defer { lock.unlock() }
        items[index].libraryTrackID = track.id
        items[index].status = .available
        items[index].isYouTubeFallback = isYouTubeFallback
        items[index].lastFailureReason = nil
        items[index].lastFailureAt = nil
        liveStates[items[index].key] = .available(isYouTubeFallback: isYouTubeFallback)
        addedTracks.append(track)
        if let trackID { replacedTrackIDs.append(trackID) }
        completedCount += 1
    }

    func restoreAvailable(index: Int) {
        lock.lock()
        defer { lock.unlock() }
        let item = items[index]
        liveStates[item.key] = .available(isYouTubeFallback: item.isYouTubeFallback)
        completedCount += 1
    }

    func markFailure(index: Int, key: String, status: PersistedSubscribedTrackStatus, reason: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        items[index].status = status
        items[index].lastFailureReason = reason
        items[index].lastFailureAt = Date()
        items[index].failedAttempts += 1
        liveStates[key] = status == .notFound ? .notFound : .failed(reason: reason)
        completedCount += 1
        failureCheckpointCounter += 1
        if failureCheckpointCounter >= 5 {
            failureCheckpointCounter = 0
            return true
        }
        return false
    }

    func checkpointData() -> ([SubscribedTrackEntry], [LibraryTrack]) {
        lock.lock(); defer { lock.unlock() }
        return (items, addedTracks)
    }

    struct Snapshot: Sendable {
        var items: [SubscribedTrackEntry]
        var liveStates: [String: SubscribedTrackState]
        var addedTracks: [LibraryTrack]
        var replacedTrackIDs: [UUID]
        var errorBanner: String?
        var completedDownloads: Int
        var totalToDownload: Int
    }

    func snapshot() -> Snapshot {
        lock.lock(); defer { lock.unlock() }
        return Snapshot(
            items: items,
            liveStates: liveStates,
            addedTracks: addedTracks,
            replacedTrackIDs: replacedTrackIDs,
            errorBanner: diskFullMessage,
            completedDownloads: completedCount,
            totalToDownload: totalToDownload
        )
    }
}
