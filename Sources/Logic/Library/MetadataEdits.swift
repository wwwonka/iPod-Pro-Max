import Foundation
import iPodKit
import LibraryKit
import MediaKit
import MetadataKit
import PluginKit

/// Values already used in the library, offered while typing.
public struct MetadataSuggestions: Equatable, Sendable {
    public var titles: [String] = []
    public var artists: [String] = []
    public var albums: [String] = []
    public var albumArtists: [String] = []
    public var composers: [String] = []
    public var groupings: [String] = []
    public var genres: [String] = []

    public init() {}
}

/// The new covers of an edit. Empty data removes the cover.
public struct MetadataArtwork: Sendable {
    /// For every edited song.
    public var cover: Data?
    /// The other pictures written in the files.
    public var additional: [Data]?
    /// For the songs that each get their own, when `cover` is nil.
    public var byTrack: [UUID: Data]?

    public init(cover: Data? = nil, additional: [Data]? = nil, byTrack: [UUID: Data]? = nil) {
        self.cover = cover
        self.additional = additional
        self.byTrack = byTrack
    }
}

/// Every edit of the songs' information: what the editor starts from, saving it in the files and in
/// the library, and filling what is missing from the online services.
@MainActor
public final class MetadataEdits {
    private let session: LibrarySession
    private let organization: MusicFolderOrganization
    private let activity: PlayerActivityController

    /// Lyrics services brought by the plug-ins, asked each time.
    public var lyricsProviders: @MainActor () -> [any LyricsLookupProvider] = { [] }
    /// Rows as they read after a save, for what still shows the old ones (the playing song).
    public var onSaved: @MainActor ([TrackRow]) -> Void = { _ in }

    public init(session: LibrarySession, organization: MusicFolderOrganization, activity: PlayerActivityController) {
        self.session = session
        self.organization = organization
        self.activity = activity
    }

    // MARK: What the editor starts from

    public var artworkFolder: URL? { session.loaded?.store.artwork ?? session.library?.artworkFolder }

    /// The saved song, or what its row says in a library that isn't saved (a preview).
    public func track(id: UUID) -> LibraryTrack? {
        if let track = session.loaded?.cache.tracks.first(where: { $0.id == id }) { return track }
        let key = id.uuidString
        guard let library = session.library, let row = library.allRows.first(where: { $0.id == key }) else { return nil }
        let stored = library.tracks.first { $0.id == key }
        let album = library.albums.first { $0.rows.contains { $0.id == key } }
        return LibraryTrack(
            id: id,
            path: row.path ?? stored?.path ?? "",
            title: row.title,
            artist: stored?.artist ?? (row.artist.isEmpty ? nil : row.artist),
            album: stored?.album ?? (row.album.isEmpty ? nil : row.album),
            albumArtist: stored?.albumArtist ?? album?.artist,
            genre: stored?.genre ?? album?.genre,
            year: stored?.year ?? Int(row.year) ?? Int(album?.year ?? "") ?? 0,
            trackNumber: stored?.trackNumber ?? Int(row.number) ?? 0,
            discNumber: stored?.discNumber ?? 0,
            durationMs: stored?.durationMs ?? 0,
            fileExtension: URL(fileURLWithPath: row.path ?? "").pathExtension,
            hasLyrics: row.hasLyrics,
            isFavorite: row.isFavorite,
            dateAdded: row.dateAdded ?? Date(),
            artworkKey: row.artworkKey,
            lyrics: row.lyrics
        )
    }

    public var genres: [String] {
        let values = session.loaded?.cache.tracks.map(\.genre) ?? session.library?.tracks.map(\.genre) ?? []
        return Set(values.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }).sorted()
    }

    public var suggestions: MetadataSuggestions {
        var result = MetadataSuggestions()
        if let tracks = session.loaded?.cache.tracks {
            result.titles = Self.unique(tracks) { $0.title }
            result.artists = Self.unique(tracks) { $0.artist }
            result.albums = Self.unique(tracks) { $0.album }
            result.albumArtists = Self.unique(tracks) { $0.albumArtist }
            result.composers = Self.unique(tracks) { $0.composer }
            result.groupings = Self.unique(tracks) { $0.grouping }
            result.genres = Self.unique(tracks) { $0.genre }
        } else {
            let rows = session.library?.allRows ?? []
            result.titles = Self.unique(rows) { $0.title }
            result.artists = Self.unique(rows) { $0.artist }
            result.albums = Self.unique(rows) { $0.album }
        }
        return result
    }

    /// Each value once, whatever its case and accents, in the order the user's language sorts them.
    private static func unique<T>(_ items: [T], _ value: (T) -> String?) -> [String] {
        var seen = Set<String>()
        return items.compactMap { value($0)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)).inserted }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    // MARK: Saving

    /// Writes the files' tags, then the library; offers to move the files when folders are kept organized.
    public func save(_ edited: [LibraryTrack], artwork: MetadataArtwork = MetadataArtwork()) async throws {
        let tracks = try await Task.detached(priority: .utility) { try await Self.writeTags(edited, artwork: artwork) }.value
        guard session.loaded != nil else { return await showUnsaved(tracks, artwork: artwork) }
        let moves = organization.moves(for: tracks)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            session.write("metadata", completion: { [self] result in
                if case .success = result {
                    reportSaved(tracks)
                    organization.offer(moves)
                }
                continuation.resume(with: result)
            }) { cache, folder in
                let covers = Covers(artwork, in: folder)
                let byID = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
                for index in cache.tracks.indices {
                    guard var track = byID[cache.tracks[index].id] else { continue }
                    if covers.removed { track.artworkKey = nil }
                    else if let key = covers.key(for: track.id) { track.artworkKey = key }
                    cache.tracks[index] = track
                }
            }
        }
    }

    /// A library that isn't saved only shows the edit.
    private func showUnsaved(_ tracks: [LibraryTrack], artwork: MetadataArtwork) async {
        let folder = session.library?.artworkFolder
        let covers = await Task.detached(priority: .utility) { folder.map { Covers(artwork, in: $0) } }.value
        let shown = tracks.map { track -> LibraryTrack in
            var track = track
            if let key = covers?.byTrack[track.id] { track.artworkKey = key }
            return track
        }
        session.updateInMemory { $0.updatingMetadata(shown, savedArtworkKey: covers?.shared) }
        reportSaved(tracks)
    }

    private func reportSaved(_ tracks: [LibraryTrack]) {
        let ids = Set(tracks.map { $0.id.uuidString })
        if let rows = session.library?.allRows.filter({ ids.contains($0.id) }) { onSaved(rows) }
    }

    /// The covers of an edit, stored in the library's artwork folder.
    private struct Covers {
        var removed = false
        var shared: String?
        var byTrack: [UUID: String] = [:]

        init(_ artwork: MetadataArtwork, in folder: URL) {
            removed = artwork.cover?.isEmpty == true
            guard !removed, artwork.cover != nil || artwork.byTrack != nil else { return }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let store = ArtworkStore(directory: folder)
            shared = artwork.cover.flatMap { store.key(for: $0) }
            byTrack = (artwork.byTrack ?? [:]).compactMapValues { $0.isEmpty ? nil : store.key(for: $0) }
        }

        func key(for id: UUID) -> String? { shared ?? byTrack[id] }
    }

    private nonisolated static func writeTags(_ edited: [LibraryTrack], artwork: MetadataArtwork) async throws -> [LibraryTrack] {
        var tracks = edited
        for index in tracks.indices where tracks[index].source == .file && FileManager.default.fileExists(atPath: tracks[index].path) {
            let file = URL(fileURLWithPath: tracks[index].path)
            do {
                try await TagWriter.writeTags(for: tracks[index],
                                              customArtworkData: artwork.cover ?? artwork.byTrack?[tracks[index].id],
                                              additionalArtworkData: artwork.additional)
            } catch IPodDBError.unsupported {
                log("[metadata] skipping audio file tag write for \(file.lastPathComponent): ffmpeg unavailable")
                continue
            }
            tracks[index].fileFingerprint = try? FileFingerprint.read(file)
            if tracks[index].audioFingerprint == nil { tracks[index].audioFingerprint = try? AudioFingerprint.read(file) }
            if let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) {
                if let size = values.fileSize { tracks[index].fileSize = Int64(size) }
                if let modified = values.contentModificationDate { tracks[index].dateModified = modified }
            }
        }
        return tracks
    }

    // MARK: Filling what is missing

    /// Looks these songs up online and fills their missing information, covers and lyrics. The
    /// progress shows on the player, where it can be cancelled.
    public func fillMissing(_ rows: [TrackRow]) {
        guard let loaded = session.loaded else {
            activity.notice("Open a music library before looking up metadata.")
            return
        }
        let ids = Set(rows.compactMap { UUID(uuidString: $0.id) })
        let tracks = loaded.cache.tracks.filter { ids.contains($0.id) }
        guard !tracks.isEmpty else { return }

        let id = "batch-meta-" + UUID().uuidString
        let resolver = LyricsResolver(providers: LyricsResolver.defaultChain(externalProviders: lyricsProviders()))
        var task: Task<Void, Never>?
        activity.begin(id, kind: .sync, title: "Auto-Filling Metadata", immediate: true) { task?.cancel() }
        activity.progress(id, detail: "Checking \(tracks.count) track\(tracks.count == 1 ? "" : "s")…", fraction: 0)
        task = Task {
            let proposals = await BatchMetadataCoordinator.fetchProposals(
                for: tracks, lyricsResolver: resolver, hostFolder: loaded.store.hostFolder.url,
                onProgress: report(on: id, from: 0, to: 0.60))
            if Task.isCancelled { return activity.finish(id, cancelled: true) }
            guard proposals.contains(where: { $0.trackProposals.contains(where: \.hasAnyPendingWork) }) else {
                activity.progress(id, detail: "No new metadata or album art found.", fraction: 1)
                return activity.finish(id)
            }
            await apply(proposals, activityID: id)
        }
    }

    private func apply(_ proposals: [BatchMetadataCoordinator.AlbumProposal], activityID id: String) async {
        guard let store = session.loaded?.store else { return activity.finish(id) }
        let rules = organization.rules
        activity.progress(id, title: "Applying Metadata & Art", detail: "Writing tags & covers…", fraction: 0.62)
        let result = await BatchMetadataCoordinator.apply(
            proposals: proposals, store: store, musicRoots: rules.roots, organizeFolders: rules.enabled,
            onProgress: report(on: id, from: 0.62, to: 1))
        if Task.isCancelled { return activity.finish(id, cancelled: true) }
        let tracks = result.updatedTracks
        if !tracks.isEmpty {
            let byID = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
            session.write("batch-metadata", completion: { [self] _ in
                reportSaved(tracks)
                organization.offer(result.plannedMoves)
            }) { cache, _ in
                for index in cache.tracks.indices {
                    if let track = byID[cache.tracks[index].id] { cache.tracks[index] = track }
                }
            }
        }
        guard result.failed.isEmpty else { return activity.finish(id, error: result.failed.joined(separator: " · ")) }
        activity.progress(id, detail: "\(tracks.count) track\(tracks.count == 1 ? "" : "s") updated · \(result.lyricsUpdated) lyrics", fraction: 1)
        activity.finish(id)
    }

    /// Shows a step's own 0…1 progress as its part of the whole activity.
    private func report(on id: String, from start: Double, to end: Double) -> @Sendable (BatchMetadataCoordinator.BatchProgress) -> Void {
        { [activity] progress in
            Task { @MainActor in
                activity.progress(id, detail: progress.detail, fraction: progress.fraction.map { start + $0 * (end - start) })
            }
        }
    }
}
