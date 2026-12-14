import Foundation
import iPodKit
import LibraryKit

/// Read-only inspection and import support for **On This iPod** (`DeviceView`).
///
/// Everything here treats the iPod's `iTunesDB`, `ArtworkDB`, and media files as strictly
/// read-only so jukebox browsing and playback never race with or corrupt sync state.
public enum OnDeviceMusicService: Sendable {
    public struct OnDeviceTrack: Identifiable, Hashable, Sendable {
        public let id: String
        public let dbid: UInt64
        public let title: String
        public let artist: String
        public let album: String
        public let albumArtist: String
        public let genre: String
        public let composer: String
        public let section: MusicSection?
        public let trackNumber: Int
        public let discNumber: Int
        public let year: Int
        public let durationMs: UInt32
        public let compilation: Bool
        public let dateAdded: Date?
        public let ipodPath: String
        public let filePath: String?
        public let artworkKey: String?
        public let inLibrary: Bool

        public init(
            id: String,
            dbid: UInt64,
            title: String,
            artist: String,
            album: String,
            albumArtist: String,
            genre: String,
            composer: String,
            section: MusicSection?,
            trackNumber: Int,
            discNumber: Int,
            year: Int,
            durationMs: UInt32,
            compilation: Bool,
            dateAdded: Date?,
            ipodPath: String,
            filePath: String?,
            artworkKey: String?,
            inLibrary: Bool
        ) {
            self.id = id
            self.dbid = dbid
            self.title = title
            self.artist = artist
            self.album = album
            self.albumArtist = albumArtist
            self.genre = genre
            self.composer = composer
            self.section = section
            self.trackNumber = trackNumber
            self.discNumber = discNumber
            self.year = year
            self.durationMs = durationMs
            self.compilation = compilation
            self.dateAdded = dateAdded
            self.ipodPath = ipodPath
            self.filePath = filePath
            self.artworkKey = artworkKey
            self.inLibrary = inLibrary
        }
    }

    public struct Snapshot: Sendable {
        public var tracks: [OnDeviceTrack]
        public var artworkFolder: URL?

        public init(tracks: [OnDeviceTrack], artworkFolder: URL?) {
            self.tracks = tracks
            self.artworkFolder = artworkFolder
        }
    }

    public struct ImportProgress: Sendable {
        public let completed: Int
        public let total: Int
        public let currentTitle: String
    }

    public struct ImportResult: Sendable {
        public let imported: [LibraryTrack]
        public let skippedExisting: Int
        public let failedCount: Int
        public let destinationPaths: [String]
    }

    private struct LibraryMembershipIndex: Sendable {
        let audioFingerprints: Set<String>
        let fileFingerprints: Set<String>
        let trackIDs: Set<UUID>
        let durationsByMetadata: [String: [Int]]
        let manifestEntriesByDBID: [UInt64: TransferManifest.Entry]

        init(libraryTracks: [LibraryTrack], manifest: TransferManifest?) {
            self.audioFingerprints = Set(libraryTracks.compactMap(\.audioFingerprint).filter { !$0.isEmpty })
            self.fileFingerprints = Set(libraryTracks.compactMap(\.fileFingerprint).filter { !$0.isEmpty })
            self.trackIDs = Set(libraryTracks.map(\.id))
            var durations: [String: [Int]] = [:]
            durations.reserveCapacity(libraryTracks.count)
            for t in libraryTracks {
                let key = Self.metadataKey(title: t.title, artist: t.artist ?? "", album: t.album ?? "")
                durations[key, default: []].append(t.durationMs)
            }
            self.durationsByMetadata = durations
            self.manifestEntriesByDBID = Dictionary(
                (manifest?.tracks ?? []).map { ($0.dbid, $0) },
                uniquingKeysWith: { first, _ in first }
            )
        }

        func contains(_ track: IPodTrack) -> Bool {
            contains(
                dbid: track.dbid,
                title: track.title ?? "",
                artist: track.artist ?? "",
                album: track.album ?? "",
                durationMs: track.durationMs
            )
        }

        func contains(_ track: OnDeviceTrack) -> Bool {
            contains(
                dbid: track.dbid,
                title: track.title,
                artist: track.artist,
                album: track.album,
                durationMs: track.durationMs
            )
        }

        private func contains(dbid: UInt64, title: String, artist: String, album: String, durationMs: UInt32) -> Bool {
            if let entry = manifestEntriesByDBID[dbid] {
                if let afp = entry.audioFingerprint, !afp.isEmpty, audioFingerprints.contains(afp) {
                    return true
                }
                if !entry.fingerprint.isEmpty, fileFingerprints.contains(entry.fingerprint) {
                    return true
                }
                if trackIDs.contains(entry.sourceID) {
                    return true
                }
                return false
            }

            let key = Self.metadataKey(title: title, artist: artist, album: album)
            guard let candidates = durationsByMetadata[key] else { return false }
            let targetMs = Int(durationMs)
            return candidates.contains { abs($0 - targetMs) <= 3_000 }
        }

        private static func metadataKey(title: String, artist: String, album: String) -> String {
            "\(norm(title))|\(norm(artist))|\(norm(album))"
        }

        private static func norm(_ value: String) -> String {
            value.trimmingCharacters(in: .whitespacesAndNewlines)
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        }
    }

    // MARK: - Loading (strictly read-only on device)

    /// Reads `iTunesDB` + `ArtworkDB` + `manifest.json` from `device` and caches decoded thumbnails under `artworkCacheRoot`.
    /// Never writes anything to the iPod volume.
    public static func loadSnapshot(
        device: IPodDevice,
        libraryTracks: [LibraryTrack],
        artworkCacheRoot: URL?
    ) throws -> Snapshot {
        let db = try device.readDatabase()
        let manifest = try? DeviceDataFolder(mountPoint: device.mountPoint)
            .readChecked(TransferManifest.self, from: "manifest.json")
        let membership = LibraryMembershipIndex(libraryTracks: libraryTracks, manifest: manifest)

        let artworkExtraction = extractArtwork(device: device, cacheRoot: artworkCacheRoot)
        let music = DeviceTrackRemoval.musicTracks(in: db)

        let tracks = music.map { t in
            OnDeviceTrack(
                id: String(t.dbid),
                dbid: t.dbid,
                title: t.title ?? "",
                artist: t.artist ?? "",
                album: t.album ?? "",
                albumArtist: t.albumArtist ?? "",
                genre: t.genre ?? "",
                composer: t.composer ?? "",
                section: t.section,
                trackNumber: Int(t.trackNumber),
                discNumber: Int(t.discNumber),
                year: Int(t.year),
                durationMs: t.durationMs,
                compilation: t.compilation != 0,
                dateAdded: t.timeAdded,
                ipodPath: t.ipodPath,
                filePath: t.fileURL(mountPoint: device.mountPoint)?.path,
                artworkKey: artworkExtraction.keysByDBID[t.dbid],
                inLibrary: membership.contains(t)
            )
        }
        return Snapshot(tracks: tracks, artworkFolder: artworkExtraction.folder)
    }

    /// Re-evaluates `inLibrary` purely in memory after library edits or imports, without re-reading the device.
    public static func recomputingMembership(
        _ tracks: [OnDeviceTrack],
        device: IPodDevice,
        libraryTracks: [LibraryTrack]
    ) -> [OnDeviceTrack] {
        let manifest = try? DeviceDataFolder(mountPoint: device.mountPoint)
            .readChecked(TransferManifest.self, from: "manifest.json")
        let membership = LibraryMembershipIndex(libraryTracks: libraryTracks, manifest: manifest)
        return tracks.map { t in
            let present = membership.contains(t)
            guard present != t.inLibrary else { return t }
            return OnDeviceTrack(
                id: t.id,
                dbid: t.dbid,
                title: t.title,
                artist: t.artist,
                album: t.album,
                albumArtist: t.albumArtist,
                genre: t.genre,
                composer: t.composer,
                section: t.section,
                trackNumber: t.trackNumber,
                discNumber: t.discNumber,
                year: t.year,
                durationMs: t.durationMs,
                compilation: t.compilation,
                dateAdded: t.dateAdded,
                ipodPath: t.ipodPath,
                filePath: t.filePath,
                artworkKey: t.artworkKey,
                inLibrary: present
            )
        }
    }

    private static func extractArtwork(
        device: IPodDevice,
        cacheRoot: URL?
    ) -> (folder: URL?, keysByDBID: [UInt64: String]) {
        guard let cacheRoot,
              let artworkData = try? Data(contentsOf: device.artworkDBURL),
              !artworkData.isEmpty,
              let records = try? ArtworkDBReader.parse(artworkData),
              !records.isEmpty else {
            return (nil, [:])
        }

        let dbAttrs = try? device.artworkDBURL.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let stamp = "\(dbAttrs?.fileSize ?? artworkData.count)-\(Int(dbAttrs?.contentModificationDate?.timeIntervalSince1970 ?? 0))"
        let safeID = sanitizeCacheSegment(device.id)
        let deviceRoot = cacheRoot.appendingPathComponent(safeID, isDirectory: true)
        let stampFolder = deviceRoot.appendingPathComponent(stamp, isDirectory: true)

        let fm = FileManager.default
        if let siblings = try? fm.contentsOfDirectory(at: deviceRoot, includingPropertiesForKeys: nil) {
            for sibling in siblings where sibling.lastPathComponent != stamp {
                try? fm.removeItem(at: sibling)
            }
        }
        try? fm.createDirectory(at: stampFolder, withIntermediateDirectories: true)

        struct UniqueThumb {
            let key: String
            let ref: ArtworkDBReader.ThumbnailRef
        }

        var keysByDBID: [UInt64: String] = [:]
        var uniqueBySlice: [String: UniqueThumb] = [:]
        let formats = device.coverArtFormats

        for record in records {
            let candidates = record.thumbnails.sorted { lhs, rhs in
                if lhs.size != rhs.size { return lhs.size > rhs.size }
                return lhs.width * lhs.height > rhs.width * rhs.height
            }
            guard let best = candidates.first(where: {
                ArtworkDBReader.ithmbURL(for: $0.filename, artworkDir: device.artworkDir).map {
                    fm.fileExists(atPath: $0.path)
                } ?? false
            }) else { continue }

            let sliceID = "\(best.filename)|\(best.offset)|\(best.size)"
            let artKey: String
            if let existing = uniqueBySlice[sliceID] {
                artKey = existing.key
            } else {
                let hashBytes = SHA1.hash(Array(sliceID.utf8))
                artKey = "ipod-" + hashBytes.prefix(12).map { String(format: "%02x", $0) }.joined()
                uniqueBySlice[sliceID] = UniqueThumb(key: artKey, ref: best)
            }
            keysByDBID[record.trackDBID] = artKey
        }

        let artworkDir = device.artworkDir
        for item in uniqueBySlice.values {
            let outURL = stampFolder.appendingPathComponent("\(item.key).jpg", isDirectory: false)
            if fm.fileExists(atPath: outURL.path) { continue }
            guard let pixelBuffer = ArtworkDBReader.readPixelBuffer(thumbnail: item.ref, artworkDir: artworkDir, formats: formats),
                  let jpeg = ImageLoading.jpegData(from: pixelBuffer, quality: 0.85) else {
                continue
            }
            try? jpeg.write(to: outURL, options: .atomic)
        }

        return (stampFolder, keysByDBID)
    }

    // MARK: - Importing selected songs from iPod

    /// Copies the selected tracks from the iPod volume into `musicRoot` (respecting `keepOrganized`)
    /// and indexes them into `LibraryTrack`s. Never modifies files or databases on the iPod.
    public static func importTracks(
        _ selected: [OnDeviceTrack],
        musicRoot: URL,
        keepOrganized: Bool,
        existingTracks: [LibraryTrack],
        artworkDir: URL,
        progress: (@Sendable (ImportProgress) -> Void)? = nil
    ) async -> ImportResult {
        guard !selected.isEmpty else {
            return ImportResult(imported: [], skippedExisting: 0, failedCount: 0, destinationPaths: [])
        }
        let fm = FileManager.default
        try? fm.createDirectory(at: musicRoot, withIntermediateDirectories: true)
        try? fm.createDirectory(at: artworkDir, withIntermediateDirectories: true)

        let existingAudioFPs = Set(existingTracks.compactMap(\.audioFingerprint).filter { !$0.isEmpty })
        let existingFileFPs = Set(existingTracks.compactMap(\.fileFingerprint).filter { !$0.isEmpty })
        let reserved = ReservedPaths(existingTracks.map {
            URL(fileURLWithPath: $0.path).standardizedFileURL.path
        })
        let artworkStore = ArtworkStore(directory: artworkDir)

        let workerLimit = max(1, min(4, ProcessInfo.processInfo.activeProcessorCount))
        let total = selected.count

        struct ItemOutcome: Sendable {
            var track: LibraryTrack?
            var skipped: Bool = false
            var failed: Bool = false
            var title: String
        }

        var outcomes: [ItemOutcome] = []
        outcomes.reserveCapacity(total)
        var completed = 0

        await withTaskGroup(of: ItemOutcome.self) { group in
            var index = 0
            func enqueueNext() {
                guard index < selected.count else { return }
                let item = selected[index]
                index += 1
                group.addTask(priority: .utility) {
                    guard let sourcePath = item.filePath else {
                        return ItemOutcome(track: nil, failed: true, title: item.title)
                    }
                    let srcURL = URL(fileURLWithPath: sourcePath)
                    guard fm.fileExists(atPath: srcURL.path) else {
                        return ItemOutcome(track: nil, failed: true, title: item.title)
                    }

                    // Skip tracks whose audio stream or whole-file fingerprint is already in this library.
                    if let afp = try? AudioFingerprint.read(srcURL), existingAudioFPs.contains(afp) {
                        return ItemOutcome(track: nil, skipped: true, title: item.title)
                    }
                    if let ffp = try? FileFingerprint.read(srcURL), existingFileFPs.contains(ffp) {
                        return ItemOutcome(track: nil, skipped: true, title: item.title)
                    }

                    let candidateURL = reserveDestinationURL(
                        for: item,
                        sourceURL: srcURL,
                        musicRoot: musicRoot,
                        keepOrganized: keepOrganized,
                        reserved: reserved
                    )

                    do {
                        try fm.createDirectory(at: candidateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try fm.copyItem(at: srcURL, to: candidateURL)
                        let rel = FolderImporter.relativePath(of: candidateURL, base: musicRoot.standardizedFileURL.path)
                        let stableID = FolderImporter.stableID(for: rel)
                        guard var libraryTrack = await FolderImporter.makeTrack(
                            from: candidateURL,
                            id: stableID,
                            artwork: artworkStore,
                            musicRoots: [musicRoot]
                        ) else {
                            try? fm.removeItem(at: candidateURL)
                            return ItemOutcome(track: nil, failed: true, title: item.title)
                        }
                        libraryTrack.fileFingerprint = try? FileFingerprint.read(candidateURL)
                        return ItemOutcome(track: libraryTrack, title: libraryTrack.title)
                    } catch {
                        try? fm.removeItem(at: candidateURL)
                        return ItemOutcome(track: nil, failed: true, title: item.title)
                    }
                }
            }

            for _ in 0..<min(workerLimit, selected.count) { enqueueNext() }
            for await outcome in group {
                outcomes.append(outcome)
                completed += 1
                progress?(ImportProgress(completed: completed, total: total, currentTitle: outcome.title))
                enqueueNext()
            }
        }

        let imported = outcomes.compactMap(\.track)
        let skipped = outcomes.filter(\.skipped).count
        let failed = outcomes.filter(\.failed).count
        return ImportResult(
            imported: imported,
            skippedExisting: skipped,
            failedCount: failed,
            destinationPaths: imported.map(\.path)
        )
    }

    private final class ReservedPaths: @unchecked Sendable {
        private let lock = NSLock()
        private var seen: Set<String>
        init(_ initial: [String]) { self.seen = Set(initial) }
        func withLock<T>(_ body: (inout Set<String>) -> T) -> T {
            lock.lock(); defer { lock.unlock() }
            return body(&seen)
        }
    }

    private static func reserveDestinationURL(
        for track: OnDeviceTrack,
        sourceURL: URL,
        musicRoot: URL,
        keepOrganized: Bool,
        reserved: ReservedPaths
    ) -> URL {
        let ext = sourceURL.pathExtension.lowercased()
        let baseRelative: String
        if keepOrganized {
            let synthetic = LibraryTrack(
                path: sourceURL.path,
                title: track.title.isEmpty ? sourceURL.deletingPathExtension().lastPathComponent : track.title,
                artist: track.artist.isEmpty ? nil : track.artist,
                album: track.album.isEmpty ? nil : track.album,
                albumArtist: track.albumArtist.isEmpty ? nil : track.albumArtist,
                genre: track.genre.isEmpty ? nil : track.genre,
                composer: track.composer.isEmpty ? nil : track.composer,
                trackNumber: track.trackNumber,
                discNumber: track.discNumber,
                fileExtension: ext.isEmpty ? "mp3" : ext,
                compilation: track.compilation,
                section: track.section
            )
            baseRelative = LibraryOrganizer.targetRelativePath(for: synthetic)
        } else {
            let artistFolder = sanitizeFileSegment(
                !track.albumArtist.isEmpty ? track.albumArtist : (!track.artist.isEmpty ? track.artist : "Unknown Artist")
            )
            let albumFolder = sanitizeFileSegment(!track.album.isEmpty ? track.album : "Unknown Album")
            let rawStem = track.title.isEmpty ? sourceURL.deletingPathExtension().lastPathComponent : track.title
            let stem = track.trackNumber > 0
                ? String(format: "%02d - %@", track.trackNumber, sanitizeFileSegment(rawStem))
                : sanitizeFileSegment(rawStem)
            let suffix = ext.isEmpty ? "" : ".\(ext)"
            baseRelative = "\(artistFolder)/\(albumFolder)/\(stem)\(suffix)"
        }

        return reserved.withLock { seen in
            var candidate = musicRoot.appendingPathComponent(baseRelative, isDirectory: false)
            var counter = 2
            let fm = FileManager.default
            let dir = candidate.deletingLastPathComponent()
            let stem = candidate.deletingPathExtension().lastPathComponent
            let candidateExt = candidate.pathExtension
            while seen.contains(candidate.standardizedFileURL.path) || fm.fileExists(atPath: candidate.path) {
                let nextName = candidateExt.isEmpty ? "\(stem) (\(counter))" : "\(stem) (\(counter)).\(candidateExt)"
                candidate = dir.appendingPathComponent(nextName, isDirectory: false)
                counter += 1
            }
            seen.insert(candidate.standardizedFileURL.path)
            return candidate
        }
    }

    private static func sanitizeFileSegment(_ raw: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:?*\"<>|\0")
        let parts = raw.components(separatedBy: invalid).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let joined = parts.joined(separator: "_")
        if joined.isEmpty || joined == "." || joined == ".." { return "_" }
        return String(joined.prefix(120))
    }

    private static func sanitizeCacheSegment(_ raw: String) -> String {
        sanitizeFileSegment(raw).replacingOccurrences(of: " ", with: "_")
    }
}
