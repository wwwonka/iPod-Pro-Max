import Foundation
import iPodKit
import LibraryKit
import MediaKit
import PluginKit

/// Album-grouped batch metadata and lyrics lookup, Review matches diff generation,
/// and parallel batch application (filling empty fields cleanly; conflicting non-empty fields
/// require explicit user review; Section is never guessed automatically).
public enum BatchMetadataCoordinator: Sendable {
    public enum TrackField: String, CaseIterable, Codable, Sendable {
        case title = "Title"
        case artist = "Artist"
        case album = "Album"
        case albumArtist = "Album Artist"
        case genre = "Genre"
        case composer = "Composer"
        case year = "Year"
        case trackNumber = "Track #"
        case trackCount = "Track Total"
        case discNumber = "Disc #"
        case discCount = "Disc Total"
    }

    public struct FieldChange: Identifiable, Equatable, Sendable {
        public let id: String
        public let field: TrackField
        public let currentValue: String?
        public let proposedValue: String
        public var isConflict: Bool { !(currentValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        public var isAccepted: Bool

        init(trackID: UUID, field: TrackField, currentValue: String?, proposedValue: String, isAccepted: Bool) {
            self.id = "\(trackID.uuidString):\(field.rawValue)"
            self.field = field
            self.currentValue = currentValue
            self.proposedValue = proposedValue
            self.isAccepted = isAccepted
        }
    }

    public enum LyricsOutcome: Equatable, Sendable {
        case matched(plainText: String, syncedLRC: String?, source: String)
        case instrumental(source: String)
        case cachedSkip(LyricsNegativeCache.Status)
        case notFound
        case alreadyHasLyrics
    }

    public struct TrackProposal: Identifiable, Equatable, Sendable {
        public var id: UUID { track.id }
        public private(set) var track: LibraryTrack
        public private(set) var matchSource: String?
        public var changes: [FieldChange]
        public private(set) var artworkURL: URL?
        public var applyArtwork: Bool
        public private(set) var lyricsOutcome: LyricsOutcome
        public var applyLyrics: Bool

        public var hasAnyPendingWork: Bool {
            changes.contains(where: \.isAccepted) || (applyArtwork && artworkURL != nil) || (applyLyrics && isActionableLyrics)
        }

        public var isActionableLyrics: Bool {
            if case .matched = lyricsOutcome { return true }
            return false
        }

        var conflictCount: Int {
            changes.filter(\.isConflict).count
        }
    }

    public struct AlbumProposal: Identifiable, Equatable, Sendable {
        public let id: String
        public let albumTitle: String
        public let artistName: String
        public private(set) var matchSource: String?
        public var trackProposals: [TrackProposal]

        public var emptyFieldCount: Int {
            trackProposals.reduce(0) { sum, tp in sum + tp.changes.filter { !$0.isConflict && $0.isAccepted }.count }
        }

        public var conflictCount: Int {
            trackProposals.reduce(0) { $0 + $1.conflictCount }
        }

        public var lyricsMatchCount: Int {
            trackProposals.filter { if case .matched = $0.lyricsOutcome { return true }; return false }.count
        }
    }

    public struct BatchProgress: Sendable {
        var phase: String
        public private(set) var detail: String
        public private(set) var fraction: Double?
    }

    public struct ApplyResult: Sendable {
        public internal(set) var updatedTracks: [LibraryTrack] = []
        public internal(set) var plannedMoves: [LibraryOrganizer.PlannedMove] = []
        public internal(set) var lyricsUpdated: Int = 0
        var lrcSaved: Int = 0
        var tagsWritten: Int = 0
        public internal(set) var failed: [String] = []
    }

    /// Groups tracks by normalized `(albumArtist/artist, album, folder fallback)` so each album release
    /// is queried once first before falling back per track.
    static func groupAlbums(_ tracks: [LibraryTrack]) -> [[LibraryTrack]] {
        var order: [String] = []
        var grouped: [String: [LibraryTrack]] = [:]
        for t in tracks where t.kind == nil || t.kind == .song {
            let album = (t.album ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let albumArtist = (t.albumArtist ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let folder = URL(fileURLWithPath: t.path).deletingLastPathComponent().path.lowercased()
            let key: String
            if !album.isEmpty && !albumArtist.isEmpty {
                key = "aa:\(albumArtist)|\(album)"
            } else if !album.isEmpty {
                key = "dir-alb:\(folder)|\(album)"
            } else {
                key = "dir:\(folder)"
            }
            if grouped[key] == nil { order.append(key) }
            grouped[key, default: []].append(t)
        }
        return order.compactMap { grouped[$0] }.map { albumTracks in
            albumTracks.sorted {
                if $0.discNumber != $1.discNumber { return $0.discNumber < $1.discNumber }
                if $0.trackNumber != $1.trackNumber { return $0.trackNumber < $1.trackNumber }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
        }
    }

    /// Builds `FieldChange` items comparing existing `LibraryTrack` fields against `MetadataMatch`.
    /// Empty fields default to accepted; non-empty differing fields are flagged as conflicts (unchecked).
    /// `MusicSection` is intentionally NEVER guessed or modified.
    static func diffFields(track: LibraryTrack, match: MetadataMatch) -> [FieldChange] {
        var out: [FieldChange] = []

        func compareString(_ field: TrackField, current: String?, proposed: String?, treatPlaceholderTitle: Bool = false) {
            guard let prop = proposed?.trimmingCharacters(in: .whitespacesAndNewlines), !prop.isEmpty else { return }
            let curTrim = current?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let isEmpty: Bool
            if treatPlaceholderTitle {
                let stem = URL(fileURLWithPath: track.path).deletingPathExtension().lastPathComponent
                isEmpty = curTrim.isEmpty || (curTrim == stem && track.artist == nil && track.album == nil)
            } else {
                isEmpty = curTrim.isEmpty
            }
            if isEmpty {
                out.append(FieldChange(trackID: track.id, field: field, currentValue: nil, proposedValue: prop, isAccepted: true))
            } else if curTrim.caseInsensitiveCompare("Unknown Album") == .orderedSame
                        || curTrim.caseInsensitiveCompare("Unknown Artist") == .orderedSame {
                out.append(FieldChange(trackID: track.id, field: field, currentValue: nil, proposedValue: prop, isAccepted: true))
            } else if curTrim.caseInsensitiveCompare(prop) != .orderedSame {
                out.append(FieldChange(trackID: track.id, field: field, currentValue: curTrim, proposedValue: prop, isAccepted: false))
            }
        }

        func compareInt(_ field: TrackField, current: Int, proposed: Int?) {
            guard let prop = proposed, prop > 0 else { return }
            if current <= 0 {
                out.append(FieldChange(trackID: track.id, field: field, currentValue: nil, proposedValue: "\(prop)", isAccepted: true))
            } else if current != prop {
                out.append(FieldChange(trackID: track.id, field: field, currentValue: "\(current)", proposedValue: "\(prop)", isAccepted: false))
            }
        }

        compareString(.title, current: track.title, proposed: match.title, treatPlaceholderTitle: true)
        compareString(.artist, current: track.artist, proposed: match.artist)
        compareString(.album, current: track.album, proposed: match.album)
        compareString(.albumArtist, current: track.albumArtist, proposed: match.albumArtist)
        compareString(.genre, current: track.genre, proposed: match.genre)
        compareInt(.year, current: track.year, proposed: match.year)
        compareInt(.trackNumber, current: track.trackNumber, proposed: match.trackNumber)
        compareInt(.trackCount, current: track.trackCount, proposed: match.trackCount)
        compareInt(.discNumber, current: track.discNumber, proposed: match.discNumber)
        compareInt(.discCount, current: track.discCount, proposed: match.discCount)
        return out
    }

    public static func fetchProposals(
        for tracks: [LibraryTrack],
        includeMetadata: Bool = true,
        includeLyrics: Bool = true,
        metadataService: MetadataFinderService = .shared,
        lyricsResolver: LyricsResolver = LyricsResolver(providers: LyricsResolver.defaultChain()),
        hostFolder: URL? = nil,
        forceBypassNegativeCache: Bool = false,
        onProgress: @escaping @Sendable (BatchProgress) -> Void = { _ in }
    ) async -> [AlbumProposal] {
        let albums = groupAlbums(tracks)
        guard !albums.isEmpty else { return [] }

        var negativeDoc = hostFolder.map { LyricsNegativeCache.load(hostFolder: $0) } ?? LyricsNegativeCache.Document()
        let negativeDocOriginal = negativeDoc
        let totalTracks = albums.reduce(0) { $0 + $1.count }
        var processed = 0
        var proposals: [AlbumProposal] = []
        var lastReport = Date.distantPast

        func report(_ detail: String, force: Bool = false) {
            let now = Date()
            if !force && now.timeIntervalSince(lastReport) < 0.45 { return }
            lastReport = now
            let frac = totalTracks > 0 ? Double(processed) / Double(totalTracks) : 1
            onProgress(BatchProgress(phase: "Looking up", detail: detail, fraction: frac))
        }

        for albumGroup in albums {
            if Task.isCancelled { break }
            let rep = albumGroup[0]
            let albumTitle = rep.album?.isEmpty == false ? rep.album! : "Unknown Album"
            let artistName = (rep.albumArtist?.isEmpty == false ? rep.albumArtist : rep.artist) ?? "Unknown Artist"

            var albumMatch: MetadataMatch?
            if includeMetadata, !(rep.album ?? "").isEmpty {
                let repQuery = MetadataQuery(
                    title: rep.title,
                    artist: artistName == "Unknown Artist" ? nil : artistName,
                    album: albumTitle,
                    durationMs: rep.durationMs,
                    filePath: rep.path
                )
                let candidates = await metadataService.search(query: repQuery)
                albumMatch = candidates.first
            }

            var trackProposals: [TrackProposal] = []
            // Bounded network concurrency (max 2 requests in flight per service etiquette).
            for chunkStart in stride(from: 0, to: albumGroup.count, by: 2) {
                if Task.isCancelled { break }
                let chunk = Array(albumGroup[chunkStart..<min(chunkStart + 2, albumGroup.count)])
                let resolvedChunk = await withTaskGroup(of: (Int, TrackProposal, LyricsNegativeCache.Entry?).self) { group in
                    for (offset, track) in chunk.enumerated() {
                        let cachedNeg: LyricsNegativeCache.Entry?
                        if let fp = track.audioFingerprint ?? track.fileFingerprint, !forceBypassNegativeCache {
                            let key = LyricsNegativeCache.cacheKey(fingerprint: fp, title: track.title, artist: track.artist, album: track.album)
                            cachedNeg = LyricsNegativeCache.freshEntry(in: negativeDoc, key: key)
                        } else {
                            cachedNeg = nil
                        }
                        group.addTask {
                            await resolveTrackProposal(
                                track: track,
                                albumMatch: albumMatch,
                                includeMetadata: includeMetadata,
                                includeLyrics: includeLyrics,
                                cachedNegative: cachedNeg,
                                metadataService: metadataService,
                                lyricsResolver: lyricsResolver
                            )
                        }
                        _ = offset
                    }
                    var items: [(UUID, TrackProposal, LyricsNegativeCache.Entry?)] = []
                    for await (_, prop, neg) in group {
                        items.append((prop.track.id, prop, neg))
                    }
                    let byID = Dictionary(items.map { ($0.0, ($0.1, $0.2)) }, uniquingKeysWith: { a, _ in a })
                    return chunk.compactMap { byID[$0.id] }
                }

                for (prop, negEntry) in resolvedChunk {
                    trackProposals.append(prop)
                    if let negEntry {
                        negativeDoc.entries[negEntry.key] = negEntry
                    }
                    processed += 1
                    report("\(processed) of \(totalTracks): \(prop.track.title)")
                }
            }

            let source = trackProposals.compactMap(\.matchSource).first ?? albumMatch?.source
            proposals.append(AlbumProposal(
                id: "\(artistName)|\(albumTitle)|\(rep.id.uuidString)",
                albumTitle: albumTitle,
                artistName: artistName,
                matchSource: source,
                trackProposals: trackProposals
            ))
        }

        if let hostFolder, negativeDoc != negativeDocOriginal {
            try? LyricsNegativeCache.save(negativeDoc, hostFolder: hostFolder)
        }
        onProgress(BatchProgress(phase: "Review matches", detail: "\(proposals.count) album\(proposals.count == 1 ? "" : "s") checked", fraction: 1))
        return proposals
    }

    private static func pickVerifiedArtworkURL(
        track: LibraryTrack,
        matches: [MetadataMatch],
        chosenMatch: MetadataMatch?,
        albumMatch: MetadataMatch?,
        metadataService: MetadataFinderService
    ) async -> URL? {
        guard track.artworkKey == nil else { return nil }
        var candidates: [URL] = []
        if let u = chosenMatch?.artworkURL { candidates.append(u) }
        for m in matches {
            if let u = m.artworkURL { candidates.append(u) }
        }
        if let u = albumMatch?.artworkURL { candidates.append(u) }
        guard !candidates.isEmpty else { return nil }
        if let working = await metadataService.fetchFirstWorkingArtwork(from: candidates) {
            return working.url
        }
        return nil
    }

    private static func resolveTrackProposal(
        track: LibraryTrack,
        albumMatch: MetadataMatch?,
        includeMetadata: Bool,
        includeLyrics: Bool,
        cachedNegative: LyricsNegativeCache.Entry?,
        metadataService: MetadataFinderService,
        lyricsResolver: LyricsResolver
    ) async -> (Int, TrackProposal, LyricsNegativeCache.Entry?) {
        var chosenMatch: MetadataMatch?
        var allMatches: [MetadataMatch] = []
        if includeMetadata {
            let trackQuery = MetadataQuery(
                title: track.title,
                artist: track.artist,
                album: track.album,
                durationMs: track.durationMs,
                filePath: track.path
            )
            let matches = await metadataService.search(query: trackQuery)
            allMatches = matches
            chosenMatch = matches.first ?? albumMatch.map { base in
                MetadataMatch(
                    id: base.id,
                    source: base.source,
                    score: base.score,
                    title: track.title,
                    artist: base.artist,
                    album: base.album,
                    albumArtist: base.albumArtist,
                    year: base.year,
                    trackNumber: track.trackNumber > 0 ? track.trackNumber : nil,
                    trackCount: base.trackCount,
                    discNumber: base.discNumber,
                    discCount: base.discCount,
                    genre: base.genre,
                    musicBrainzReleaseID: base.musicBrainzReleaseID,
                    artworkURL: base.artworkURL
                )
            }
        }

        let changes = chosenMatch.map { diffFields(track: track, match: $0) } ?? []
        let artworkURL = await pickVerifiedArtworkURL(
            track: track,
            matches: allMatches,
            chosenMatch: chosenMatch,
            albumMatch: albumMatch,
            metadataService: metadataService
        )

        var effectiveTitle = track.title
        var effectiveArtist = track.artist
        var effectiveAlbum = track.album
        for ch in changes where ch.isAccepted {
            switch ch.field {
            case .title: effectiveTitle = ch.proposedValue
            case .artist: effectiveArtist = ch.proposedValue
            case .album: effectiveAlbum = ch.proposedValue
            default: break
            }
        }

        var lyricsOutcome: LyricsOutcome = .alreadyHasLyrics
        var newNegativeEntry: LyricsNegativeCache.Entry?
        if includeLyrics && !track.hasLyrics {
            if let cachedNegative {
                lyricsOutcome = .cachedSkip(cachedNegative.status)
            } else {
                let query = LyricsQuery(
                    title: effectiveTitle,
                    artist: effectiveArtist,
                    album: effectiveAlbum,
                    durationSeconds: track.durationMs > 0 ? track.durationMs / 1000 : nil
                )
                let fp = track.audioFingerprint ?? track.fileFingerprint ?? track.id.uuidString
                let cacheKey = LyricsNegativeCache.cacheKey(
                    fingerprint: fp,
                    title: effectiveTitle,
                    artist: effectiveArtist,
                    album: effectiveAlbum
                )
                switch await lyricsResolver.resolve(query: query) {
                case .matched(.lyrics(let plain, let syncedLRC, let source)):
                    lyricsOutcome = .matched(plainText: plain, syncedLRC: syncedLRC, source: source)
                case .matched(.instrumental(let source)):
                    lyricsOutcome = .instrumental(source: source)
                    newNegativeEntry = LyricsNegativeCache.Entry(key: cacheKey, status: .instrumental, providersChecked: [source])
                case .notFound(let providersChecked):
                    lyricsOutcome = .notFound
                    newNegativeEntry = LyricsNegativeCache.Entry(key: cacheKey, status: .notFound, providersChecked: providersChecked)
                }
            }
        }

        let prop = TrackProposal(
            track: track,
            matchSource: chosenMatch?.source,
            changes: changes,
            artworkURL: artworkURL,
            applyArtwork: artworkURL != nil,
            lyricsOutcome: lyricsOutcome,
            applyLyrics: { if case .matched = lyricsOutcome { return true }; return false }()
        )
        return (0, prop, newNegativeEntry)
    }

    /// Writes approved tag edits and lyrics across tracks using bounded parallelism, updates fingerprints,
    /// saves `.lrc` sidecars in `Hosts/<hostID>/Lyrics/`, and accumulates any organized-folder moves
    /// so the caller prompts the user only once.
    public static func apply(
        proposals: [AlbumProposal],
        store: PortableLibraryStore? = nil,
        musicRoots: [URL] = [],
        organizeFolders: Bool = false,
        metadataService: MetadataFinderService = .shared,
        onProgress: @escaping @Sendable (BatchProgress) -> Void = { _ in }
    ) async -> ApplyResult {
        let items = proposals.flatMap(\.trackProposals).filter(\.hasAnyPendingWork)
        guard !items.isEmpty else { return ApplyResult() }

        // Deduplicate artwork downloads per unique URL before spawning file workers.
        var artworkCache: [URL: Data] = [:]
        let uniqueArtURLs = Set(items.compactMap { ($0.applyArtwork ? $0.artworkURL : nil) })
        for url in uniqueArtURLs {
            if Task.isCancelled { break }
            if let data = await metadataService.fetchArtworkData(from: url), !data.isEmpty {
                artworkCache[url] = data
            }
        }

        var result = ApplyResult()
        let hostFolder = store?.hostFolder.url
        let total = items.count
        var done = 0
        var lastReport = Date.distantPast
        let artworkStore = store.map { ArtworkStore(directory: $0.artwork) }

        let artSnapshot = artworkCache
        let workers = max(1, ProcessInfo.processInfo.activeProcessorCount / 2)

        await withTaskGroup(of: (LibraryTrack?, String?, Bool, Bool).self) { group in
            var iter = items.makeIterator()
            func enqueueNext() {
                guard let prop = iter.next(), !Task.isCancelled else { return }
                group.addTask(priority: .utility) {
                    var updated = prop.track
                    for change in prop.changes where change.isAccepted {
                        switch change.field {
                        case .title: updated.title = change.proposedValue
                        case .artist: updated.artist = change.proposedValue
                        case .album: updated.album = change.proposedValue
                        case .albumArtist: updated.albumArtist = change.proposedValue
                        case .genre: updated.genre = change.proposedValue
                        case .composer: updated.composer = change.proposedValue
                        case .year: if let v = Int(change.proposedValue) { updated.year = v }
                        case .trackNumber: if let v = Int(change.proposedValue) { updated.trackNumber = v }
                        case .trackCount: if let v = Int(change.proposedValue) { updated.trackCount = v }
                        case .discNumber: if let v = Int(change.proposedValue) { updated.discNumber = v }
                        case .discCount: if let v = Int(change.proposedValue) { updated.discCount = v }
                        }
                    }

                    var lyricsWritten = false
                    var lrcWritten = false
                    if prop.applyLyrics {
                        switch prop.lyricsOutcome {
                        case .matched(let plainText, let syncedLRC, _):
                            updated.lyrics = plainText
                            updated.customLyrics = true
                            updated.hasLyrics = LyricsText.isReal(plainText)
                            lyricsWritten = updated.hasLyrics
                            if let syncedLRC, let hostFolder {
                                let fp = updated.audioFingerprint ?? updated.fileFingerprint ?? updated.id.uuidString
                                try? LyricsStorage.writeLRC(syncedLRC, fingerprint: fp, hostFolder: hostFolder)
                                lrcWritten = true
                            }
                        case .instrumental:
                            updated.lyrics = nil
                            updated.customLyrics = true
                            updated.hasLyrics = false
                        default:
                            break
                        }
                    }

                    let artData = prop.applyArtwork ? prop.artworkURL.flatMap { artSnapshot[$0] } : nil
                    if let artData, let artworkStore, let key = artworkStore.key(for: artData) {
                        updated.artworkKey = key
                    }

                    do {
                        try await TagWriter.writeTags(for: updated, customArtworkData: artData)
                        let fileURL = URL(fileURLWithPath: updated.path)
                        let attrs = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                        if let size = attrs?.fileSize { updated.fileSize = Int64(size) }
                        updated.dateModified = attrs?.contentModificationDate ?? Date()
                        if updated.audioFingerprint == nil {
                            updated.audioFingerprint = try? AudioFingerprint.read(fileURL)
                        }
                        updated.fileFingerprint = try? FileFingerprint.read(fileURL)
                        return (updated, nil, lyricsWritten, lrcWritten)
                    } catch {
                        return (nil, "\(prop.track.title): \(error.localizedDescription)", false, false)
                    }
                }
            }

            for _ in 0..<workers { enqueueNext() }
            for await (updated, err, lyricsWrote, lrcWrote) in group {
                done += 1
                if let updated {
                    result.updatedTracks.append(updated)
                    result.tagsWritten += 1
                    if lyricsWrote { result.lyricsUpdated += 1 }
                    if lrcWrote { result.lrcSaved += 1 }
                } else if let err {
                    result.failed.append(err)
                }
                let now = Date()
                if now.timeIntervalSince(lastReport) >= 0.45 || done == total {
                    lastReport = now
                    onProgress(BatchProgress(
                        phase: "Writing tags",
                        detail: "\(done) of \(total) tracks",
                        fraction: Double(done) / Double(total)
                    ))
                }
                enqueueNext()
            }
        }

        if organizeFolders, !musicRoots.isEmpty, !result.updatedTracks.isEmpty {
            result.plannedMoves = LibraryOrganizer.planMoves(for: result.updatedTracks, musicRoots: musicRoots)
        }
        return result
    }
}
