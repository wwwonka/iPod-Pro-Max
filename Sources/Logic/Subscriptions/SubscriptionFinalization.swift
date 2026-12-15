import Foundation
import LibraryKit

/// Finalizes subscription library mutations: saves through `LibrarySession`, waits for pending
/// edits, removes unreferenced tracks and trashes obsolete files under a single `exclusive`
/// hold so no queued write can interleave between the saved check and disk cleanup.
enum SubscriptionFinalization {
    @MainActor private static var pendingCount = 0
    @MainActor private static var waiters: [CheckedContinuation<Void, Never>] = []

    /// Waits until every in-flight finalization pass has completed (used by tests).
    @MainActor
    static func waitForIdle() async {
        guard pendingCount > 0 else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    /// Queues a `LibrarySession` write and, after the save and any pending edits settle, removes
    /// unreferenced `candidateIDs` from `cache.tracks` and trashes their files in `folder` while
    /// holding `LibrarySession` exclusion.
    @MainActor
    static func writeAndTrashUnreferenced(
        session: LibrarySession,
        folder: DownloadFolder?,
        candidateIDs: Set<UUID>,
        candidateTracks: [LibraryTrack],
        removeTracksOnlyInFolder: Bool = false,
        mutate: @escaping @Sendable (inout PortableLibraryCache) -> Void
    ) {
        session.write("subscription", scope: .full, completion: { result in
            guard case .success = result, let folder, !candidateIDs.isEmpty else { return }
            pendingCount += 1
            Task(priority: .utility) { @MainActor in
                defer {
                    pendingCount -= 1
                    if pendingCount == 0 {
                        let current = waiters
                        waiters = []
                        for waiter in current { waiter.resume() }
                    }
                }
                await finalizeCleanup(
                    session: session,
                    folder: folder,
                    candidateIDs: candidateIDs,
                    candidateTracks: candidateTracks,
                    removeTracksOnlyInFolder: removeTracksOnlyInFolder
                )
            }
        }) { cache, _ in
            mutate(&cache)
        }
    }

    @MainActor
    private static func finalizeCleanup(
        session: LibrarySession,
        folder: DownloadFolder,
        candidateIDs: Set<UUID>,
        candidateTracks: [LibraryTrack],
        removeTracksOnlyInFolder: Bool
    ) async {
        do {
            try await session.flush()
            try await session.exclusiveSaveIfNeeded("subscription", scope: .full, apply: { cache in
                let removableIDs = unreferencedTrackIDs(candidateIDs: candidateIDs, savedCache: cache)
                guard !removableIDs.isEmpty else { return false }
                let beforeCount = cache.tracks.count
                cache.tracks.removeAll { track in
                    guard removableIDs.contains(track.id) else { return false }
                    return !removeTracksOnlyInFolder || folder.contains(URL(fileURLWithPath: track.path))
                }
                return cache.tracks.count != beforeCount
            }, afterSave: { savedCache in
                await Task.detached(priority: .utility) {
                    let allCandidates = mergeTracks(candidateTracks, savedCache.tracks)
                    let files = unreferencedFiles(
                        candidateIDs: candidateIDs,
                        candidateTracks: allCandidates,
                        savedCache: savedCache,
                        folder: folder
                    )
                    guard !files.isEmpty else { return }
                    folder.trash(files)
                }.value
            })
        } catch {
            // Save failed or was refused: leave files on disk untouched.
        }
    }

    private nonisolated static func mergeTracks(_ primary: [LibraryTrack], _ secondary: [LibraryTrack]) -> [LibraryTrack] {
        var seen = Set(primary.map(\.id))
        var merged = primary
        for track in secondary where seen.insert(track.id).inserted {
            merged.append(track)
        }
        return merged
    }

    /// Returns track IDs from `candidateIDs` not referenced by any playlist in `savedCache`.
    private nonisolated static func unreferencedTrackIDs(
        candidateIDs: Set<UUID>,
        savedCache: PortableLibraryCache
    ) -> Set<UUID> {
        let referencedIDs = Set(savedCache.playlists.flatMap(\.trackIDs))
        return candidateIDs.subtracting(referencedIDs)
    }

    /// Returns file URLs in `folder` for `candidateIDs` that are not referenced by any playlist
    /// or live track path in `savedCache`.
    nonisolated static func unreferencedFiles(
        candidateIDs: Set<UUID>,
        candidateTracks: [LibraryTrack],
        savedCache: PortableLibraryCache,
        folder: DownloadFolder
    ) -> [URL] {
        guard !candidateIDs.isEmpty else { return [] }
        let removableIDs = unreferencedTrackIDs(candidateIDs: candidateIDs, savedCache: savedCache)
        guard !removableIDs.isEmpty else { return [] }
        let livePaths = Set(savedCache.tracks.map { URL(fileURLWithPath: $0.path).standardizedFileURL.path })
        return candidateTracks.compactMap { track -> URL? in
            guard removableIDs.contains(track.id) else { return nil }
            let url = URL(fileURLWithPath: track.path)
            guard folder.contains(url), !livePaths.contains(url.standardizedFileURL.path) else { return nil }
            return url
        }
    }
}
