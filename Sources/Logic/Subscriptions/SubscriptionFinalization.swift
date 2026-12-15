import Foundation
import LibraryKit

/// Finalizes subscription library mutations: saves through `LibrarySession`, waits for pending
/// edits under exclusion, verifies references against the actually saved library off the main
/// actor, removes unreferenced tracks, and only then trashes files that are no longer needed.
enum SubscriptionFinalization {
    /// Queues a `LibrarySession` write and, after the save and any pending edits settle, removes
    /// unreferenced `candidateIDs` from `cache.tracks` and trashes their files in `folder`.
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
            Task(priority: .utility) { @MainActor in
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
        guard let savedCache = await settledSavedCache(of: session) else { return }
        let (removableIDs, allCandidates) = await Task.detached(priority: .utility) {
            let ids = unreferencedTrackIDs(candidateIDs: candidateIDs, savedCache: savedCache)
            let combined = mergeTracks(candidateTracks, savedCache.tracks)
            return (ids, combined)
        }.value
        guard !removableIDs.isEmpty else { return }

        let removed = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            session.write("subscription", scope: .full, completion: { result in
                if case .success = result { continuation.resume(returning: true) }
                else { continuation.resume(returning: false) }
            }) { cache, _ in
                let referenced = Set(cache.playlists.flatMap(\.trackIDs))
                let toRemove = removableIDs.subtracting(referenced)
                guard !toRemove.isEmpty else { return }
                cache.tracks.removeAll { track in
                    guard toRemove.contains(track.id) else { return false }
                    return !removeTracksOnlyInFolder || folder.contains(URL(fileURLWithPath: track.path))
                }
            }
        }
        guard removed, let finalCache = await settledSavedCache(of: session) else { return }

        await Task.detached(priority: .utility) {
            let files = unreferencedFiles(
                candidateIDs: candidateIDs,
                candidateTracks: allCandidates,
                savedCache: finalCache,
                folder: folder
            )
            guard !files.isEmpty else { return }
            folder.trash(files)
        }.value
    }

    @MainActor
    private static func settledSavedCache(of session: LibrarySession) async -> PortableLibraryCache? {
        do {
            try await session.flush()
            return try await session.exclusive { session.loaded?.cache }
        } catch {
            return nil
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
