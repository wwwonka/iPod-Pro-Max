import Foundation
import LibraryKit

/// Finalizes subscription library mutations: saves through `LibrarySession`, verifies references
/// against the actually saved library, and only then trashes files that are no longer needed.
@MainActor
enum SubscriptionFinalization {
    /// Queues a `LibrarySession` write and, only after the save succeeds, trashes any files in
    /// `folder` for `candidateIDs` that are no longer referenced by the saved library.
    static func writeAndTrashUnreferenced(
        session: LibrarySession,
        folder: DownloadFolder?,
        candidateIDs: Set<UUID>,
        candidateTracks: [LibraryTrack],
        mutate: @escaping @Sendable (inout PortableLibraryCache) -> Void
    ) {
        session.write("subscription", scope: .full, completion: { result in
            guard case .success = result,
                  let folder,
                  !candidateIDs.isEmpty,
                  let savedCache = session.loaded?.cache else { return }
            let files = unreferencedFiles(
                candidateIDs: candidateIDs,
                candidateTracks: candidateTracks,
                savedCache: savedCache,
                folder: folder
            )
            guard !files.isEmpty else { return }
            Task.detached(priority: .utility) { folder.trash(files) }
        }) { cache, _ in
            mutate(&cache)
        }
    }

    /// Returns file URLs in `folder` for `candidateIDs` that are not referenced by any playlist
    /// or live track path in `savedCache`.
    static func unreferencedFiles(
        candidateIDs: Set<UUID>,
        candidateTracks: [LibraryTrack],
        savedCache: PortableLibraryCache,
        folder: DownloadFolder
    ) -> [URL] {
        guard !candidateIDs.isEmpty else { return [] }
        let referencedIDs = Set(savedCache.playlists.flatMap(\.trackIDs))
        let livePaths = Set(savedCache.tracks.map { URL(fileURLWithPath: $0.path).standardizedFileURL.path })
        let removableIDs = candidateIDs.subtracting(referencedIDs)
        guard !removableIDs.isEmpty else { return [] }
        return candidateTracks.compactMap { track -> URL? in
            guard removableIDs.contains(track.id) else { return nil }
            let url = URL(fileURLWithPath: track.path)
            guard folder.contains(url), !livePaths.contains(url.standardizedFileURL.path) else { return nil }
            return url
        }
    }
}
