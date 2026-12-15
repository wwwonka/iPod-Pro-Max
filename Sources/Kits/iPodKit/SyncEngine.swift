//
//  SyncEngine.swift
//  iPod Pro Max
//
//  Coordinates a device sync: reads the iPod database and play counts, plans additions and removals,
//  delegates file transfers, rebuilds playlists/artwork/photos, and commits iTunesDB safely.
//

import Foundation
import LibraryKit

public struct SyncOptions: Sendable {
    public var additiveOnly = false
    public var removeUnknownTracks = true
    public var writeArtwork = true
    public var syncPodcasts = true
    public var syncPhotos = true
    public var useAlbumArtistForGrouping = true
    public var maxParallelCopies = 1
    /// Tracks belonging to other hosts in manifest.json; preserved during mirror sync unless
    /// `removeUnknownTracks` is true.
    public var preservedOtherHostDBIDs: Set<UInt64> = []

    public init() {}
}

public struct SyncProgress: Sendable {
    public var phase: String
    public var detail: String = ""
    /// 0…1, or nil when indeterminate
    public var fraction: Double?
    /// While copying: the item's 1-based position in this run, the run's item count and its name,
    /// so a caller can count items queued after the run started into the total.
    public var item: Int?
    public var itemCount: Int?
    public var itemName: String?

    public init(phase: String, detail: String = "", fraction: Double? = nil, item: Int? = nil, itemCount: Int? = nil, itemName: String? = nil) {
        self.phase = phase
        self.detail = detail
        self.fraction = fraction
        self.item = item
        self.itemCount = itemCount
        self.itemName = itemName
    }
}

public struct SyncResult: Sendable {
    public var record: DeviceSyncRecord
    public var added = 0
    public var removed = 0
    public var kept = 0
    public var failed: [String] = []
    public var trackStats: [UUID: (playCount: Int, lastPlayed: Date?, rating: Int?)] = [:]
    public var episodeStats: [UUID: (played: Bool, positionMs: Int)] = [:]
    public var log: [String] = []
    public var bytesCopied: Int64 = 0
    public var photosWritten = 0

    public init(record: DeviceSyncRecord, failed: [String] = [], trackStats: [UUID: (playCount: Int, lastPlayed: Date?, rating: Int?)] = [:], episodeStats: [UUID: (played: Bool, positionMs: Int)] = [:], log: [String] = [], bytesCopied: Int64 = 0) {
        self.record = record
        self.failed = failed
        self.trackStats = trackStats
        self.episodeStats = episodeStats
        self.log = log
        self.bytesCopied = bytesCopied
    }
}

/// Immutable snapshot of what the library wants on the device.
public struct SyncRequest: Sendable {
    public var device: IPodDevice
    public var record: DeviceSyncRecord
    public var tracks: [LibraryTrack]
    public var playlists: [LibraryPlaylist]
    public var shows: [PodcastShow]
    public var artworkDir: URL
    public var transcodeDir: URL
    public var photoCacheDir: URL
    public var photoSelection: PhotoSelection
    public var options: SyncOptions
    /// Image decoding and media conversion (MediaKit).
    public var media: any SyncMediaServices
    /// Where photos come from (the Photos app on the Mac); nil skips photos.
    public var photoLibrary: (any PhotoLibrarySource)? = nil

    public init(device: IPodDevice, record: DeviceSyncRecord, tracks: [LibraryTrack], playlists: [LibraryPlaylist], shows: [PodcastShow], artworkDir: URL, transcodeDir: URL, photoCacheDir: URL, photoSelection: PhotoSelection, options: SyncOptions, media: any SyncMediaServices, photoLibrary: (any PhotoLibrarySource)? = nil) {
        self.device = device
        self.record = record
        self.tracks = tracks
        self.playlists = playlists
        self.shows = shows
        self.artworkDir = artworkDir
        self.transcodeDir = transcodeDir
        self.photoCacheDir = photoCacheDir
        self.photoSelection = photoSelection
        self.options = options
        self.media = media
        self.photoLibrary = photoLibrary
    }
}

public enum SyncError: LocalizedError, Sendable {
    case cancelled
    case notEnoughSpace(needed: Int64, available: Int64)
    case unsupportedDevice(String)
    case writeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .cancelled: return "Sync was cancelled."
        case .notEnoughSpace(let needed, let available):
            return "Not enough free space on the iPod. Needs \(ByteCountFormatter.string(fromByteCount: needed, countStyle: .file)) but only \(ByteCountFormatter.string(fromByteCount: available, countStyle: .file)) is free."
        case .unsupportedDevice(let s): return s
        case .writeFailed(let s): return s
        }
    }
}

public final class SyncEngine: @unchecked Sendable {
    public typealias ProgressHandler = @Sendable (SyncProgress) -> Void

    private let request: SyncRequest
    /// Naming and ordering rules saved on this iPod (RepriseOS when none).
    private let rules: DeviceTagRules
    private let progress: ProgressHandler
    private var log: [String] = []
    private let musicFolderRoundRobin = RoundRobin()

    public init(request: SyncRequest, progress: @escaping ProgressHandler) {
        self.request = request
        self.progress = progress
        rules = DeviceTagRules.stored(atMountPoint: request.device.mountPoint)
    }

    private func report(_ phase: String, _ detail: String = "", fraction: Double? = nil) {
        progress(SyncProgress(phase: phase, detail: detail, fraction: fraction))
    }

    private func note(_ s: String) {
        log.append(s)
    }

    private func checkCancelled() throws {
        if Task.isCancelled { throw SyncError.cancelled }
        if request.options.additiveOnly { try DeviceDataFolder(mountPoint: request.device.mountPoint).requireAvailableStorage() }
    }

    // MARK: - Run

    public func run() async throws -> SyncResult {
        let device = request.device
        var record = request.record
        var result = SyncResult(record: record)
        var recovery = SyncDeviceWriter.MediaRecovery()
        defer { recovery.cleanUp(device: device) }

        if device.supportLevel == .unsupported {
            throw SyncError.unsupportedDevice("\(device.displayModelName) isn't supported by iPod Pro Max 1.0. iPod Video, iPod nano (1st/2nd gen), iPod photo, iPod mini and older click-wheel iPods work today.")
        }

        try checkCancelled()
        report("Reading iPod", "Opening the iPod database…")
        var db = try device.readDatabase()
        note("Read \(db.tracks.count) tracks and \(db.playlists.count) playlists from the iPod.")
        var pendingPlayCountsHash = importPlayCounts(device: device, db: &db, record: record, result: &result)

        report("Planning", "Comparing library and iPod…")
        let resolvedTracks = await SyncTransfer.resolveAudiobookTracks(request.tracks, transcodeDir: request.transcodeDir, media: request.media, note: note)
        let plan = try makePlan(db: db, tracks: resolvedTracks)
        result.failed.append(contentsOf: plan.failedMessages)
        result.kept += plan.keptCount
        for line in plan.notes { note(line) }

        try SyncTransfer.removeTracks(
            plan.removals,
            request: request,
            rules: rules,
            db: &db,
            record: &record,
            result: &result,
            recovery: &recovery,
            pendingPlayCountsHash: &pendingPlayCountsHash,
            checkCancelled: checkCancelled,
            report: report,
            note: note
        )
        recovery.seedProtectedPaths(from: db, mountPoint: device.mountPoint)

        let transfer = SyncTransfer(
            request: request,
            rules: rules,
            musicFolderRoundRobin: musicFolderRoundRobin,
            checkCancelled: { try self.checkCancelled() },
            report: progress,
            note: note
        )
        var trackIDByDBID = plan.trackIDByDBID
        var episodeIDByDBID = plan.episodeIDByDBID
        try await transfer.copyAdditions(
            plan.additions,
            bytesNeeded: plan.bytesNeeded,
            db: &db,
            record: &record,
            result: &result,
            trackIDByDBID: &trackIDByDBID,
            episodeIDByDBID: &episodeIDByDBID,
            recovery: &recovery
        )

        try checkCancelled()
        let libraryByID = Dictionary(resolvedTracks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var episodeByID: [UUID: (PodcastShow, PodcastEpisode)] = [:]
        for s in request.shows { for e in s.episodes { episodeByID[e.id] = (s, e) } }
        SyncTransfer.refreshMetadata(
            request: request,
            rules: rules,
            db: &db,
            record: &record,
            trackIDByDBID: trackIDByDBID,
            episodeIDByDBID: episodeIDByDBID,
            libraryByID: libraryByID,
            episodeByID: episodeByID
        )

        try checkCancelled()
        report("Playlists", "Rebuilding playlists…")
        if !request.options.additiveOnly {
            SyncDeviceWriter.rebuildPlaylists(request: request, db: &db, record: &record, trackIDByDBID: trackIDByDBID)
        } else if request.options.syncPodcasts {
            // Additive: nothing else is touched, but the Podcasts menu reads this playlist.
            SyncDeviceWriter.refreshPodcastsPlaylist(db: &db)
        }

        if request.options.additiveOnly { try DeviceDataFolder(mountPoint: device.mountPoint).requireAvailableStorage() }
        try checkCancelled()
        if request.options.writeArtwork && device.supportsArtwork {
            report("Artwork", "Preparing album art…", fraction: 0)
            try await SyncDeviceWriter.writeArtwork(
                request: request,
                db: &db,
                trackIDByDBID: trackIDByDBID,
                episodeIDByDBID: episodeIDByDBID,
                libraryByID: libraryByID,
                episodeByID: episodeByID,
                checkCancelled: checkCancelled,
                report: report,
                note: note
            )
        } else if !request.options.additiveOnly {
            for i in db.tracks.indices { db.tracks[i].hasArtwork = 0x02; db.tracks[i].mhiiLink = 0; db.tracks[i].artworkCount = 0 }
        }

        if plan.wantPhotos {
            try checkCancelled()
            let progressHandler = progress
            do {
                result.photosWritten = try SyncDeviceWriter.writePhotos(
                    request: request,
                    tzOffset: db.tzOffset,
                    report: { phase, detail, fraction in progressHandler(SyncProgress(phase: phase, detail: detail, fraction: fraction)) },
                    note: note
                )
            } catch {
                note("Photos failed: \(error.localizedDescription)")
                result.failed.append("Photos: \(error.localizedDescription)")
            }
        }

        report("Finishing", "Writing the iPod database…")
        try SyncDeviceWriter.commitDatabase(
            request: request,
            rules: rules,
            db: &db,
            recovery: &recovery,
            markRecoveryCommitted: true,
            playCountsPendingHash: pendingPlayCountsHash,
            note: note
        )
        pendingPlayCountsHash = nil

        record.lastSync = Date()
        record.deviceName = db.name
        result.record = record
        result.log = log
        report("Done", "Sync complete.", fraction: 1)
        return result
    }

    private func makePlan(db: ITunesDatabase, tracks: [LibraryTrack]) throws -> SyncPlan {
        let device = request.device
        let record = request.record
        let deviceTracks = Dictionary(db.tracks.map { ($0.dbid, $0) }, uniquingKeysWith: { first, _ in first })
        func existingFile(_ dbid: UInt64?) -> UInt64? {
            guard let dbid, let url = deviceTracks[dbid]?.fileURL(mountPoint: device.mountPoint),
                  FileManager.default.fileExists(atPath: url.path) else { return nil }
            return dbid
        }

        let trackInputs = tracks.map { track in
            let exists = track.fileExists
            let onDevice = exists ? existingFile(record.trackDBIDs[track.id]) : nil
            let needsFix = onDevice != nil && !request.options.additiveOnly && needsLyricsFix(track, record: record)
            return SyncPlanner.TrackInput(track: track, sourceExists: exists, onDevice: onDevice, needsLyricsFix: needsFix)
        }

        var episodes: [SyncPlanner.EpisodeInput] = []
        if request.options.syncPodcasts && device.supportsPodcasts && record.syncPodcasts {
            for show in request.shows {
                for episode in show.episodesToSync() where episode.isDownloaded {
                    guard let source = episode.localURL else { continue }
                    let onDevice = existingFile(record.episodeDBIDs[episode.id])
                    let size = onDevice == nil
                        ? episode.fileSize ?? (try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
                        : 0
                    episodes.append(.init(show: show, episode: episode, source: source, onDevice: onDevice, fileSize: size))
                }
            }
        }

        let stats = device.volumeStats()
        var photoBytes: Int64?
        if let library = request.photoLibrary, request.options.syncPhotos, record.photosEnabled,
           device.generation.supportsPhotos, !request.photoSelection.isEmpty || library.exportsWithoutSelection {
            let size = device.generation.photoFormats.reduce(0) { $0 + $1.bytesPerImage }
            let count = library.isAuthorized ? library.estimatedCount(selection: request.photoSelection) : 0
            photoBytes = Int64(size) * Int64(count)
        }
        let plan = SyncPlanner.build(tracks: trackInputs, episodes: episodes, deviceTracks: db.tracks,
                                     record: record, options: request.options, photoBytes: photoBytes)
        try plan.checkSpace(stats)
        return plan
    }

    /// The firmware can't read v2.4 lyrics tags. Re-copy only when the track hasn't already been fixed.
    private func needsLyricsFix(_ track: LibraryTrack, record: DeviceSyncRecord) -> Bool {
        guard track.hasLyrics, track.fileExtension.lowercased() == "mp3" else { return false }
        if let modified = track.dateModified, record.lyricsFixedDates[track.id] == modified { return false }
        return (LyricsTagFixup.id3Version(of: track.url) ?? 0) >= 4
    }

    // MARK: - Play counts

    /// Reads and merges `Play Counts` into `db`, returning its SHA-1 hash so the file is deleted
    /// only after the database that absorbed it is committed.
    private func importPlayCounts(device: IPodDevice, db: inout ITunesDatabase, record: DeviceSyncRecord, result: inout SyncResult) -> String? {
        let fm = FileManager.default
        if let pendingData = try? Data(contentsOf: device.playCountsPendingURL),
           let pending = try? JSONDecoder().decode(SyncDeviceWriter.PlayCountsPending.self, from: pendingData) {
            if let pcData = try? Data(contentsOf: device.playCountsURL),
               let dbData = try? Data(contentsOf: device.iTunesDBURL),
               SyncDeviceWriter.sha1Hex(dbData) == pending.expectedDBSHA1,
               SyncDeviceWriter.sha1Hex(pcData) == pending.playCountsSHA1 {
                // Previous sync committed the database that already absorbed this Play Counts file
                // and stopped before deleting it; clean it up without re-applying.
                try? fm.removeItem(at: device.playCountsURL)
                try? fm.removeItem(at: device.playCountsPendingURL)
                note("Cleaned up previously committed Play Counts file.")
                return nil
            }
            try? fm.removeItem(at: device.playCountsPendingURL)
        }

        guard let data = try? Data(contentsOf: device.playCountsURL), !data.isEmpty else { return nil }
        do {
            let entries = try PlayCountsFile.parse(data, tzOffset: db.tzOffset)
            let trackIDByDBID = Dictionary(record.trackDBIDs.map { ($0.value, $0.key) }, uniquingKeysWith: { a, _ in a })
            let episodeIDByDBID = Dictionary(record.episodeDBIDs.map { ($0.value, $0.key) }, uniquingKeysWith: { a, _ in a })
            for (i, e) in entries.enumerated() where i < db.tracks.count {
                let dbid = db.tracks[i].dbid
                if let tid = trackIDByDBID[dbid], e.playCount > 0 || (e.rating ?? 0) > 0 {
                    result.trackStats[tid] = (Int(e.playCount), e.timePlayed, e.rating.map { Int($0 / 20) })
                }
                if let eid = episodeIDByDBID[dbid] {
                    let played = e.playCount > 0 || db.tracks[i].markUnplayed == 0x01
                    if played || e.bookmarkTimeMs > 0 {
                        result.episodeStats[eid] = (played, Int(e.bookmarkTimeMs))
                    }
                }
            }
            PlayCountsFile.apply(entries, to: &db.tracks)
            note("Imported play counts for \(entries.count) tracks.")
            return SyncDeviceWriter.sha1Hex(data)
        } catch {
            note("Play Counts file could not be read: \(error.localizedDescription)")
            return nil
        }
    }
}

public final class RoundRobin: @unchecked Sendable {
    private var counter = Int.random(in: 0..<1000)
    public func next(modulo: Int) -> Int {
        counter += 1
        return counter % max(modulo, 1)
    }
}

// MARK: - Import from iPod

public enum IPodImporter: Sendable {
    /// Copies every track on the iPod into `destination`/Artist/Album/ and returns the copied files.
    public static func importAll(from device: IPodDevice, to destination: URL, progress: @Sendable (Int, Int) -> Void) throws -> [URL] {
        let db = try device.readDatabase()
        let fm = FileManager.default
        var out: [URL] = []
        let tracks = db.tracks
        for (i, t) in tracks.enumerated() {
            progress(i, tracks.count)
            guard let src = t.fileURL(mountPoint: device.mountPoint), fm.fileExists(atPath: src.path) else { continue }
            let artist = sanitize(t.isPodcast ? "Podcasts" : (t.albumArtist ?? t.artist ?? "Unknown Artist"))
            let album = sanitize(t.album ?? "Unknown Album")
            let dir = destination.appendingPathComponent(artist).appendingPathComponent(album)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            var name = ""
            if t.trackNumber > 0 { name += String(format: "%02d ", t.trackNumber) }
            name += sanitize(t.title ?? src.deletingPathExtension().lastPathComponent)
            var dest = dir.appendingPathComponent(name).appendingPathExtension(src.pathExtension)
            var n = 2
            while fm.fileExists(atPath: dest.path) {
                dest = dir.appendingPathComponent("\(name) \(n)").appendingPathExtension(src.pathExtension)
                n += 1
            }
            try fm.copyItem(at: src, to: dest)
            out.append(dest)
        }
        progress(tracks.count, tracks.count)
        return out
    }

    private static func sanitize(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/:\\?*\"<>|")
        let cleaned = s.components(separatedBy: bad).joined(separator: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Untitled" : String(cleaned.prefix(120))
    }
}

/// The LCD line of a running transfer. Items dropped while it runs count into the total at once,
/// so the person sees their new songs were taken into the synchronization.
public enum TransferProgressText {
    /// `done`: items copied by earlier runs of this transfer; `queued`: items waiting for the next run.
    public static func detail(_ p: SyncProgress, done: Int, queued: Int) -> String {
        guard let item = p.item, let count = p.itemCount else { return p.detail.isEmpty ? p.phase : "\(p.phase): \(p.detail)" }
        let line = "\(p.phase) \(done + item) of \(done + count + queued)"
        return p.itemName.map { "\(line): \($0)" } ?? line
    }
}
