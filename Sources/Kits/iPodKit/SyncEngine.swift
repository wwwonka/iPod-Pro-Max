//
//  SyncEngine.swift
//  iPod Pro Max
//
//  Performs a sync: reads the iPod database and play counts, copies new songs and podcast episodes,
//  removes deselected ones, rebuilds playlists and artwork, and writes the database back.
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
        let fm = FileManager.default
        var allocatedFiles: [URL] = []
        var referencedFiles = Set<URL>()
        var databaseCommitted = false
        defer {
            if request.options.additiveOnly {
                for file in allocatedFiles where !databaseCommitted || !referencedFiles.contains(file) { try? fm.removeItem(at: file) }
            }
        }

        switch device.supportLevel {
        case .unsupported:
            throw SyncError.unsupportedDevice("\(device.displayModelName) isn't supported by iPod Pro Max 1.0. iPod Video, iPod nano (1st/2nd gen), iPod photo, iPod mini and older click-wheel iPods work today.")
        default: break
        }

        try checkCancelled()
        // 1. Read the database and play counts.
        report("Reading iPod", "Opening the iPod database…")
        var db = try device.readDatabase()
        note("Read \(db.tracks.count) tracks and \(db.playlists.count) playlists from the iPod.")
        try importPlayCounts(device: device, db: &db, record: record, result: &result)

        // 2. Figure out what should be on the device.
        report("Planning", "Comparing library and iPod…")
        let resolvedTracks = await resolveAudiobookTracks(request.tracks)
        let dbidsOnDevice = Set(db.tracks.map(\.dbid))
        let ourDBIDs = Set(record.trackDBIDs.values).union(record.episodeDBIDs.values)

        struct Add {
            let libraryTrack: LibraryTrack?
            let episode: (show: PodcastShow, ep: PodcastEpisode)?
            let source: URL
            let estimatedSize: Int64
        }
        var adds: [Add] = []
        var desiredDBIDs = Set<UInt64>()
        var trackIDByDBID: [UInt64: UUID] = [:]
        var episodeIDByDBID: [UInt64: UUID] = [:]

        for t in resolvedTracks {
            guard t.fileExists else {
                result.failed.append("Missing file: \(t.title)")
                continue
            }
            if let dbid = record.trackDBIDs[t.id], dbidsOnDevice.contains(dbid), deviceFileExists(db, dbid: dbid) {
                if !request.options.additiveOnly && needsLyricsFix(t, record: record) {
                    note("Re-copying “\(t.title)” to fix its lyrics tag on this iPod.")
                } else {
                    desiredDBIDs.insert(dbid)
                    trackIDByDBID[dbid] = t.id
                    continue
                }
            }
            let estimate: Int64
            if t.isVideo {
                estimate = Int64(Double(t.durationMs) / 1000 * Double(IPodVideo.videoBitrate + IPodVideo.audioBitrate) / 8)
            } else if t.needsTranscode {
                estimate = Int64(Double(t.durationMs) / 1000 * 256_000 / 8)
            } else {
                estimate = t.fileSize
            }
            adds.append(Add(libraryTrack: t, episode: nil, source: t.url, estimatedSize: max(estimate, 1)))
        }

        if request.options.syncPodcasts && device.supportsPodcasts && record.syncPodcasts {
            for show in request.shows {
                for ep in show.episodesToSync() where ep.isDownloaded {
                    if let dbid = record.episodeDBIDs[ep.id], dbidsOnDevice.contains(dbid), deviceFileExists(db, dbid: dbid) {
                        desiredDBIDs.insert(dbid)
                        episodeIDByDBID[dbid] = ep.id
                        continue
                    }
                    let size = ep.fileSize ?? (try? ep.localURL!.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) } ?? 0
                    adds.append(Add(libraryTrack: nil, episode: (show, ep), source: ep.localURL!, estimatedSize: max(size, 1)))
                }
            }
        }

        // 3. Removals.
        var removals: [IPodTrack] = []
        for t in db.tracks where !request.options.additiveOnly && !desiredDBIDs.contains(t.dbid) {
            if ourDBIDs.contains(t.dbid) {
                removals.append(t)
            } else if request.options.preservedOtherHostDBIDs.contains(t.dbid) {
                if request.options.removeUnknownTracks { removals.append(t) }
                else { result.kept += 1 }
            } else if request.options.removeUnknownTracks {
                removals.append(t)
            } else {
                result.kept += 1
            }
        }

        // 4. Space check.
        let stats = device.volumeStats()
        let bytesFreed = removals.reduce(Int64(0)) { $0 + Int64($1.fileSize) }
        var bytesNeeded = adds.reduce(Int64(0)) { $0 + $1.estimatedSize }
        let wantPhotos = request.photoLibrary != nil && request.options.syncPhotos && record.photosEnabled && device.generation.supportsPhotos && (!request.photoSelection.isEmpty || request.photoLibrary?.exportsWithoutSelection == true)
        if wantPhotos {
            let perPhoto = device.generation.photoFormats.reduce(0) { $0 + $1.bytesPerImage }
            bytesNeeded += Int64(perPhoto) * Int64(estimatedPhotoCount())
        }
        let margin: Int64 = 48 * 1024 * 1024
        if stats.total > 0, bytesNeeded + margin > stats.free + bytesFreed {
            throw SyncError.notEnoughSpace(needed: bytesNeeded + margin, available: stats.free + bytesFreed)
        }
        note("Plan: add \(adds.count), remove \(removals.count), keep \(desiredDBIDs.count).")

        // 5. Remove tracks.
        if !removals.isEmpty {
            report("Removing", "Removing \(removals.count) item\(removals.count == 1 ? "" : "s")…", fraction: 0)
            let removedIDs = Set(removals.map(\.dbid))
            for (i, t) in removals.enumerated() {
                try checkCancelled()
                if let url = t.fileURL(mountPoint: device.mountPoint), fm.fileExists(atPath: url.path) {
                    try? fm.removeItem(at: url)
                }
                report("Removing", t.title ?? "", fraction: Double(i + 1) / Double(removals.count))
            }
            db.tracks.removeAll { removedIDs.contains($0.dbid) }
            for i in db.playlists.indices { db.playlists[i].memberDBIDs.removeAll { removedIDs.contains($0) } }
            result.removed = removals.count
            record.trackDBIDs = record.trackDBIDs.filter { !removedIDs.contains($0.value) }
            record.episodeDBIDs = record.episodeDBIDs.filter { !removedIDs.contains($0.value) }
        }

        // 6. Copy new items.
        try ensureMusicFolders(device: device)
        let folderCount = device.musicFolderCount()
        var copied: Int64 = 0
        for (i, add) in adds.enumerated() {
            try checkCancelled()
            let name = add.libraryTrack?.title ?? add.episode?.ep.title ?? add.source.lastPathComponent
            progress(SyncProgress(phase: "Copying", detail: "\(i + 1) of \(adds.count): \(name)", fraction: bytesNeeded > 0 ? Double(copied) / Double(bytesNeeded) : nil,
                                  item: i + 1, itemCount: adds.count, itemName: name))
            do {
                var source = add.source
                var ext = source.pathExtension.lowercased()
                /// A copy made only for this transfer, deleted once it is on the iPod.
                var temporarySource: URL?
                defer { if let temporarySource { try? fm.removeItem(at: temporarySource) } }
                if let t = add.libraryTrack, t.isVideo {
                    let base = bytesNeeded > 0 ? Double(copied) / Double(bytesNeeded) : 0
                    let share = bytesNeeded > 0 ? Double(add.estimatedSize) / Double(bytesNeeded) : 0
                    let label = "\(i + 1) of \(adds.count): \(name)"
                    let handler = progress
                    source = try await request.media.cachedIPodVideo(for: t, cacheDir: request.transcodeDir) { f in
                        handler(SyncProgress(phase: "Converting video", detail: "\(label) — \(Int(f * 100))%", fraction: base + share * f,
                                             item: i + 1, itemCount: adds.count, itemName: name))
                    }
                    ext = "m4v"
                } else if let t = add.libraryTrack, t.needsTranscode {
                    progress(SyncProgress(phase: "Converting", detail: "\(i + 1) of \(adds.count): \(name)", fraction: bytesNeeded > 0 ? Double(copied) / Double(bytesNeeded) : nil,
                                          item: i + 1, itemCount: adds.count, itemName: name))
                    source = try await request.media.cachedAAC(for: t, cacheDir: request.transcodeDir)
                    ext = "m4a"
                } else if let t = add.libraryTrack, t.hasLyrics, ext == "mp3" {
                    // The classic's Lyrics screen only reads plain-text ID3v2.3 USLT; rewrite v2.4 and strip LRC tags cleanly.
                    let dest = request.transcodeDir.appendingPathComponent("Lyrics").appendingPathComponent("\(t.id.uuidString).mp3")
                    if let fixed = try LyricsTagFixup.ensureID3v23(for: source, destination: dest) {
                        source = fixed
                        note("Prepared plain ID3v2.3 lyrics for iPod: \(name)")
                    }
                    record.lyricsFixedDates[t.id] = t.dateModified ?? Date()
                } else if let t = add.libraryTrack, !t.hasLyrics, ext == "mp3" {
                    // An empty/instrumental lyrics frame makes the iPod show "Lyrics not available": copy without it.
                    let dest = fm.temporaryDirectory.appendingPathComponent("ippm-lyrics-\(UUID().uuidString).mp3")
                    if let cleaned = try LyricsTagFixup.withoutLyrics(for: source, destination: dest) {
                        source = cleaned; temporarySource = cleaned
                    }
                    record.lyricsFixedDates[t.id] = t.dateModified ?? Date()
                }
                try checkCancelled()
                let (ipodPath, destURL) = try allocateDestination(device: device, folderCount: folderCount, ext: ext)
                if request.options.additiveOnly { allocatedFiles.append(destURL) }
                try fm.copyItem(at: source, to: destURL)
                let realSize = (try? destURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) } ?? add.estimatedSize
                copied += add.estimatedSize
                result.bytesCopied += realSize

                var track: IPodTrack
                if let t = add.libraryTrack {
                    track = makeTrack(from: t, ipodPath: ipodPath, fileSize: UInt32(clamping: realSize), extOnDevice: ext)
                    if let reserved = record.trackDBIDs[t.id] { track.dbid = reserved }
                    record.trackDBIDs[t.id] = track.dbid
                    trackIDByDBID[track.dbid] = t.id
                } else if let (show, ep) = add.episode {
                    track = makeTrack(show: show, episode: ep, ipodPath: ipodPath, fileSize: UInt32(clamping: realSize), extOnDevice: ext)
                    if let reserved = record.episodeDBIDs[ep.id] { track.dbid = reserved }
                    record.episodeDBIDs[ep.id] = track.dbid
                    episodeIDByDBID[track.dbid] = ep.id
                } else { continue }
                if request.options.additiveOnly { db.tracks.removeAll { $0.dbid == track.dbid } }
                db.tracks.append(track)
                referencedFiles.insert(destURL)
                desiredDBIDs.insert(track.dbid)
                result.added += 1
            } catch let e as SyncError {
                throw e
            } catch {
                result.failed.append("\(name): \(error.localizedDescription)")
                note("Failed: \(name) — \(error.localizedDescription)")
            }
        }

        // 7. Refresh mutable metadata on tracks we manage.
        let libraryByID = Dictionary(resolvedTracks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var episodeByID: [UUID: (PodcastShow, PodcastEpisode)] = [:]
        for s in request.shows { for e in s.episodes { episodeByID[e.id] = (s, e) } }
        for i in db.tracks.indices {
            let dbid = db.tracks[i].dbid
            if let tid = trackIDByDBID[dbid], let lt = libraryByID[tid] {
                let fields = DeviceTrackFields.make(for: lt, groupByAlbumArtist: request.options.useAlbumArtistForGrouping, rules: rules)
                if lt.rating > 0 { db.tracks[i].rating = UInt8(lt.rating * 20) }
                db.tracks[i].title = lt.title
                db.tracks[i].artist = fields.artist
                db.tracks[i].album = fields.album
                db.tracks[i].albumArtist = fields.albumArtist
                db.tracks[i].genre = fields.genre
                db.tracks[i].composer = fields.composer
                db.tracks[i].section = lt.resolvedSection
                db.tracks[i].year = UInt32(max(lt.year, 0))
                db.tracks[i].trackNumber = UInt32(max(lt.trackNumber, 0))
                db.tracks[i].trackCount = UInt32(max(lt.trackCount, 0))
                db.tracks[i].discNumber = UInt32(max(lt.discNumber, 0))
                db.tracks[i].discCount = UInt32(max(lt.discCount, 0))
                db.tracks[i].compilation = fields.compilation ? 1 : 0
                db.tracks[i].lyricsFlag = lt.hasLyrics ? 1 : 0
                db.tracks[i].sortArtist = fields.sortArtist
                db.tracks[i].sortAlbumArtist = fields.sortAlbumArtist
                db.tracks[i].sortAlbum = nil

                if !request.options.additiveOnly,
                   lt.fileExtension.lowercased() == "mp3",
                   let dm = lt.dateModified,
                   record.lyricsFixedDates[lt.id] != dm,
                   let deviceURL = db.tracks[i].fileURL(mountPoint: device.mountPoint) {
                    let tempURL = request.transcodeDir.appendingPathComponent("Lyrics").appendingPathComponent("in-place-\(lt.id.uuidString).mp3")
                    defer { try? fm.removeItem(at: tempURL) }
                    if lt.hasLyrics {
                        let sourcePlain = lt.lyrics.map(LyricsText.strippedPlainText)
                        if let updated = try? LyricsTagFixup.ensureID3v23(for: deviceURL, destination: tempURL, replacementPlainLyrics: sourcePlain) {
                            _ = try? fm.replaceItemAt(deviceURL, withItemAt: updated)
                        }
                    } else if let stripped = try? LyricsTagFixup.withoutLyrics(for: deviceURL, destination: tempURL) {
                        _ = try? fm.replaceItemAt(deviceURL, withItemAt: stripped)
                    }
                    if let size = (try? deviceURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map({ UInt32(clamping: $0) }), size > 0 {
                        db.tracks[i].fileSize = size
                    }
                    record.lyricsFixedDates[lt.id] = dm
                }
            } else if let eid = episodeIDByDBID[dbid], let (show, ep) = episodeByID[eid] {
                db.tracks[i].title = ep.title
                db.tracks[i].album = show.title
                db.tracks[i].artist = show.author ?? show.title
                db.tracks[i].markUnplayed = ep.played ? 0x01 : 0x02
                if ep.playbackPositionMs > 0 { db.tracks[i].bookmarkTimeMs = UInt32(ep.playbackPositionMs) }
            }
        }

        // 8. Playlists.
        report("Playlists", "Rebuilding playlists…")
        if !request.options.additiveOnly {
            rebuildPlaylists(db: &db, record: &record, trackIDByDBID: trackIDByDBID, episodeIDByDBID: episodeIDByDBID)
        } else if request.options.syncPodcasts {
            // Additive: nothing else is touched, but the Podcasts menu reads this playlist.
            refreshPodcastsPlaylist(db: &db)
        }

        // 9. Artwork.
        if request.options.additiveOnly { try DeviceDataFolder(mountPoint: device.mountPoint).requireAvailableStorage() }
        if request.options.writeArtwork && device.supportsArtwork {
            report("Artwork", "Preparing album art…", fraction: 0)
            try await writeArtwork(device: device, db: &db, trackIDByDBID: trackIDByDBID, episodeIDByDBID: episodeIDByDBID, libraryByID: libraryByID, episodeByID: episodeByID)
        } else if !request.options.additiveOnly {
            for i in db.tracks.indices { db.tracks[i].hasArtwork = 0x02; db.tracks[i].mhiiLink = 0; db.tracks[i].artworkCount = 0 }
        }

        // 10. Photos.
        if wantPhotos {
            do {
                result.photosWritten = try writePhotos(device: device, tzOffset: db.tzOffset)
            } catch {
                note("Photos failed: \(error.localizedDescription)")
                result.failed.append("Photos: \(error.localizedDescription)")
            }
        } else if request.options.syncPhotos && record.photosEnabled && device.generation.supportsPhotos && request.photoSelection.isEmpty && request.photoLibrary?.exportsWithoutSelection != true {
            // Nothing selected: leave whatever photos are on the iPod alone.
        }

        // 11. Write the database.
        report("Finishing", "Writing the iPod database…")
        try checkCancelledForWrite()
        // Albums used to sort by a "7998 Album" key; the Artists index now orders by year itself.
        for i in db.tracks.indices where DeviceTrackFields.isLegacyChronoSortAlbum(db.tracks[i].sortAlbum, album: db.tracks[i].album) {
            db.tracks[i].sortAlbum = nil
        }
        let writer = ITunesDBWriter(database: db, checksum: device.checksumType, firewireID: device.firewireIDBytes, artistAlbumsByYear: rules.artistAlbumsByYear)
        let output = try writer.write()
        try fm.createDirectory(at: device.iTunesDir, withIntermediateDirectories: true)
        if request.options.additiveOnly, fm.fileExists(atPath: device.iTunesDBURL.path) {
            let backup = device.iTunesDBURL.appendingPathExtension("bak")
            if fm.fileExists(atPath: backup.path) { try fm.removeItem(at: backup) }
            try fm.copyItem(at: device.iTunesDBURL, to: backup)
        }
        try FileOps.writeReplacing(output.data, to: device.iTunesDBURL)
        databaseCommitted = true
        // Old-style extra files that would confuse the firmware if left stale.
        for stale in ["iTunesDB.ext", "iTunesCDB"] {
            let u = device.iTunesDir.appendingPathComponent(stale)
            if fm.fileExists(atPath: u.path) { try? fm.removeItem(at: u) }
        }
        note("Wrote iTunesDB (\(output.data.count) bytes, \(db.tracks.count) tracks, \(db.playlists.count) playlists).")

        record.lastSync = Date()
        record.deviceName = db.name
        result.record = record
        result.log = log
        report("Done", "Sync complete.", fraction: 1)
        return result
    }

    private func checkCancelledForWrite() throws {
        // Once files are on the device we still write the database so it stays consistent.
        if request.options.additiveOnly { try DeviceDataFolder(mountPoint: request.device.mountPoint).requireAvailableStorage() }
    }

    // MARK: - Play counts

    private func importPlayCounts(device: IPodDevice, db: inout ITunesDatabase, record: DeviceSyncRecord, result: inout SyncResult) throws {
        guard let data = try? Data(contentsOf: device.playCountsURL), !data.isEmpty else { return }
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
            try? FileManager.default.removeItem(at: device.playCountsURL)
        } catch {
            note("Play Counts file could not be read: \(error.localizedDescription)")
        }
    }

    // MARK: - Files

    private func deviceFileExists(_ db: ITunesDatabase, dbid: UInt64) -> Bool {
        guard let t = db.track(dbid: dbid), let url = t.fileURL(mountPoint: request.device.mountPoint) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    /// True when a track already on this iPod has lyrics tagged in a version the classic ignores, and
    /// hasn't already been re-copied (with the fix) since its current `dateModified`.
    private func needsLyricsFix(_ t: LibraryTrack, record: DeviceSyncRecord) -> Bool {
        guard t.hasLyrics, t.fileExtension.lowercased() == "mp3" else { return false }
        if let dm = t.dateModified, record.lyricsFixedDates[t.id] == dm { return false } // already handled since this edit
        return (LyricsTagFixup.id3Version(of: t.url) ?? 0) >= 4
    }

    private func ensureMusicFolders(device: IPodDevice) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: device.musicDir, withIntermediateDirectories: true)
        if device.musicFolderCount() == 0 {
            for i in 0..<device.generation.defaultMusicFolderCount {
                try fm.createDirectory(at: device.musicDir.appendingPathComponent(String(format: "F%02d", i)), withIntermediateDirectories: true)
            }
        }
    }

    private func allocateDestination(device: IPodDevice, folderCount: Int, ext: String) throws -> (ipodPath: String, url: URL) {
        let count = max(folderCount, 1)
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        for _ in 0..<64 {
            let folder = String(format: "F%02d", musicFolderRoundRobin.next(modulo: count))
            let name = String((0..<4).map { _ in letters.randomElement()! }) + "." + ext
            let url = device.musicDir.appendingPathComponent(folder).appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: url.path) {
                return (":iPod_Control:Music:\(folder):\(name)", url)
            }
        }
        throw SyncError.writeFailed("Couldn't find a free file name on the iPod.")
    }

    // MARK: - Audiobook merging

    /// Multi-file audiobooks don't play well as separate iPod tracks (one bookmark per chapter, no
    /// continuous playback, no real chapter navigation). For any book with more than one chapter file,
    /// this merges them into one cached .m4b with real chapter markers and returns a single synthetic
    /// track for it — standing in for the whole book — so the rest of the pipeline (dedup, add/remove,
    /// dbid tracking) treats it exactly like any other single-file track. Single-chapter books and
    /// everything else pass through unchanged.
    private func resolveAudiobookTracks(_ tracks: [LibraryTrack]) async -> [LibraryTrack] {
        let audiobooks = tracks.filter(\.isAudiobook)
        guard !audiobooks.isEmpty else { return tracks }
        let others = tracks.filter { !$0.isAudiobook }

        let byBook = Dictionary(grouping: audiobooks) { "\($0.album ?? "")\u{1}\($0.artist ?? "")" }
        var resolved: [LibraryTrack] = []
        for (_, chapters) in byBook {
            let sorted = chapters.sorted { ($0.trackNumber, $0.title) < ($1.trackNumber, $1.title) }
            guard sorted.count > 1 else {
                resolved.append(contentsOf: sorted)
                continue
            }
            do {
                resolved.append(try await mergedAudiobookTrack(chapters: sorted))
            } catch {
                note("Couldn't merge “\(sorted.first?.album ?? "audiobook")” into one file (\(error.localizedDescription)); syncing its chapters separately instead.")
                resolved.append(contentsOf: sorted)
            }
        }
        return others + resolved
    }

    /// Caches the merge in `transcodeDir/Audiobooks`, keyed by the first chapter's (stable) id, and
    /// only redoes it when a source chapter is newer than the cached file.
    private func mergedAudiobookTrack(chapters: [LibraryTrack]) async throws -> LibraryTrack {
        let first = chapters[0]
        let cacheDir = request.transcodeDir.appendingPathComponent("Audiobooks", isDirectory: true)
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        let dest = cacheDir.appendingPathComponent("\(first.id.uuidString).m4b")

        let newestSource = chapters.compactMap { try? $0.url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }.max() ?? .distantFuture
        let cacheDate = try? dest.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        if cacheDate == nil || cacheDate! < newestSource {
            try await request.media.mergeAudiobook(chapters: chapters.map { AudiobookChapter(title: $0.title, url: $0.url, durationMs: $0.durationMs) }, to: dest)
        }

        var merged = first
        merged.title = first.album ?? first.title
        merged.trackNumber = 0
        merged.trackCount = 0
        merged.path = dest.path
        merged.fileExtension = "m4b"
        merged.durationMs = chapters.reduce(0) { $0 + $1.durationMs }
        merged.fileSize = (try? dest.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) } ?? chapters.reduce(0) { $0 + $1.fileSize }
        return merged
    }

    // MARK: - Track construction

    private func makeTrack(from t: LibraryTrack, ipodPath: String, fileSize: UInt32, extOnDevice: String) -> IPodTrack {
        var track = IPodTrack(dbid: IPodTrack.randomDBID())
        if t.isVideo { return makeVideoTrack(from: t, ipodPath: ipodPath, fileSize: fileSize) }
        let info = IPodFileType.info(forExtension: extOnDevice, isLossless: t.isLossless && !t.needsTranscode)
        track.title = t.title
        // Various-artist albums (features, compilations) otherwise fragment into one Artists-list
        // entry per track and repeat the album once per artist in Cover Flow: group by album artist
        // instead of the per-track artist whenever one is tagged — unless the user turned that off.
        let fields = DeviceTrackFields.make(for: t, groupByAlbumArtist: request.options.useAlbumArtistForGrouping, rules: rules)
        track.artist = fields.artist
        track.album = fields.album
        track.albumArtist = fields.albumArtist
        track.genre = fields.genre
        track.composer = fields.composer
        track.section = t.resolvedSection
        track.comment = t.comment
        track.grouping = t.grouping
        track.ipodPath = ipodPath
        track.filetypeDescription = info.description
        track.filetypeMarker = info.marker
        track.type1 = 0
        track.type2 = info.type2
        track.unk144 = info.unk144
        track.unk126 = info.unk126
        track.compilation = fields.compilation ? 1 : 0
        track.rating = UInt8(min(max(t.rating, 0), 5) * 20)
        track.timeModified = t.dateModified ?? Date()
        track.timeAdded = Date()
        track.timePlayed = t.lastPlayed
        track.fileSize = fileSize
        track.durationMs = UInt32(max(t.durationMs, 0))
        track.trackNumber = UInt32(max(t.trackNumber, 0))
        track.trackCount = UInt32(max(t.trackCount, 0))
        track.discNumber = UInt32(max(t.discNumber, 0))
        track.discCount = UInt32(max(t.discCount, 0))
        track.year = UInt32(max(t.year, 0))
        track.bitrate = UInt32(max(t.needsTranscode ? 256 : t.bitrate, 0))
        track.sampleRate = UInt32(max(t.sampleRate, 8000))
        track.playCount = UInt32(max(t.playCount, 0))
        track.playCount2 = track.playCount
        track.bpm = UInt16(clamping: max(t.bpm, 0))
        track.mediaType = IPodMediaType.audio
        track.markUnplayed = 0x01
        track.hasArtwork = 0x02
        track.lyricsFlag = t.hasLyrics ? 1 : 0
        track.sortArtist = fields.sortArtist
        track.sortAlbumArtist = fields.sortAlbumArtist
        track.sortAlbum = nil
        if t.isAudiobook {
            track.mediaType = IPodMediaType.audiobook
            track.rememberPlaybackPosition = 1
            // Mirror the podcast track's flags (the only other "remembered position" media type
            // we write): skip in Shuffle, and flag4, which iTunes sets alongside remember-position.
            track.skipWhenShuffling = 1
            track.flag4 = 0x01
        } else if t.isPodcast {
            track.mediaType = IPodMediaType.podcast
            track.rememberPlaybackPosition = 1
            track.skipWhenShuffling = 1
            track.flag4 = 0x01
            track.markUnplayed = 0x01
        }
        return track
    }

    private func makeVideoTrack(from t: LibraryTrack, ipodPath: String, fileSize: UInt32) -> IPodTrack {
        var track = IPodTrack(dbid: IPodTrack.randomDBID())
        track.title = t.title
        track.artist = t.artist
        track.album = t.album
        track.genre = t.genre
        track.comment = t.comment
        track.ipodPath = ipodPath
        track.filetypeDescription = "MPEG-4 video file"
        track.filetypeMarker = IPodFileType.marker(forExtension: "M4V")
        track.type1 = 0
        track.type2 = 0
        track.unk144 = 0x33
        track.unk126 = 0xFFFF
        track.timeModified = t.dateModified ?? Date()
        track.timeAdded = Date()
        track.fileSize = fileSize
        track.durationMs = UInt32(max(t.durationMs, 0))
        track.year = UInt32(max(t.year, 0))
        track.bitrate = t.durationMs > 0 ? UInt32(Double(fileSize) * 8 / Double(t.durationMs)) : 0
        track.sampleRate = 44100
        switch t.videoCategory ?? .movie {
        // The iPod has no web video kind: they are listed with the movies.
        case .movie, .webVideo: track.mediaType = IPodMediaType.movie
        case .tvShow: track.mediaType = IPodMediaType.tvShow
        case .musicVideo: track.mediaType = IPodMediaType.musicVideo
        }
        track.movieFlag = 1
        track.markUnplayed = 0x01
        track.hasArtwork = 0x02
        return track
    }

    private func makeTrack(show: PodcastShow, episode ep: PodcastEpisode, ipodPath: String, fileSize: UInt32, extOnDevice: String) -> IPodTrack {
        var track = IPodTrack(dbid: IPodTrack.randomDBID())
        let info = IPodFileType.info(forExtension: extOnDevice)
        track.title = ep.title
        track.album = show.title
        track.artist = show.author ?? show.title
        track.albumArtist = show.author
        track.genre = "Podcast"
        track.description = ep.summary.map { String($0.prefix(4000)) }
        track.ipodPath = ipodPath
        track.filetypeDescription = info.description
        track.filetypeMarker = info.marker
        track.type2 = info.type2
        track.unk144 = info.unk144
        track.unk126 = info.unk126
        track.timeModified = Date()
        track.timeAdded = Date()
        track.timeReleased = ep.publishedAt
        track.fileSize = fileSize
        track.durationMs = UInt32(max(ep.durationMs ?? 0, 0))
        track.bitrate = ep.durationMs.map { $0 > 0 ? UInt32(Double(fileSize) * 8 / Double($0)) : 0 } ?? 0
        track.sampleRate = 44100
        track.mediaType = IPodMediaType.podcast
        track.flag4 = 0x01
        track.skipWhenShuffling = 1
        track.rememberPlaybackPosition = 1
        track.markUnplayed = ep.played ? 0x01 : 0x02
        track.bookmarkTimeMs = UInt32(max(ep.playbackPositionMs, 0))
        track.podcastURL = ep.enclosureURL.absoluteString
        track.podcastRSS = show.feedURL.absoluteString
        track.episodeNumber = UInt32(max(ep.episodeNumber ?? 0, 0))
        track.seasonNumber = UInt32(max(ep.seasonNumber ?? 0, 0))
        track.hasArtwork = 0x02
        return track
    }

    // MARK: - Playlists

    private func rebuildPlaylists(db: inout ITunesDatabase, record: inout DeviceSyncRecord, trackIDByDBID: [UInt64: UUID], episodeIDByDBID: [UInt64: UUID]) {
        let ourPlaylistIDs = Set(record.playlistIDs.values)
        var kept = db.playlists.filter { $0.isMaster || (!ourPlaylistIDs.contains($0.id) && !$0.isPodcasts && !$0.isSmart) }
        if kept.first(where: { $0.isMaster }) == nil {
            var mpl = IPodPlaylist(name: request.device.volumeName)
            mpl.isMaster = true
            kept.insert(mpl, at: 0)
        }
        let existingPodcastPL = db.playlists.first { $0.isPodcasts }

        // Library playlists
        var newPlaylistIDs: [UUID: UInt64] = [:]
        let dbidByTrackID = Dictionary(trackIDByDBID.map { ($0.value, $0.key) }, uniquingKeysWith: { a, _ in a })
        for pl in request.playlists {
            let members = pl.trackIDs.compactMap { dbidByTrackID[$0] }
            guard !members.isEmpty else { continue }
            var ip = IPodPlaylist(id: record.playlistIDs[pl.id] ?? IPodTrack.randomDBID(), name: pl.name)
            ip.memberDBIDs = members
            ip.timestamp = pl.dateCreated
            ip.sortOrder = 1
            kept.append(ip)
            newPlaylistIDs[pl.id] = ip.id
        }
        record.playlistIDs = newPlaylistIDs

        // Podcasts playlist: newest first, grouped by show.
        if let pp = Self.podcastsPlaylist(for: db.tracks, existing: existingPodcastPL) { kept.append(pp) }
        db.playlists = kept
    }

    /// Only the Podcasts playlist, replaced in place (additive syncs leave every other playlist alone).
    private func refreshPodcastsPlaylist(db: inout ITunesDatabase) {
        let existing = db.playlists.first { $0.isPodcasts }
        guard let pp = Self.podcastsPlaylist(for: db.tracks, existing: existing) else { return }
        if let i = db.playlists.firstIndex(where: { $0.isPodcasts }) { db.playlists[i] = pp } else { db.playlists.append(pp) }
    }

    private static func podcastsPlaylist(for tracks: [IPodTrack], existing: IPodPlaylist?) -> IPodPlaylist? {
        let podcastTracks = tracks.filter { $0.isPodcast }
        guard !podcastTracks.isEmpty else { return nil }
        var pp = existing ?? IPodPlaylist(name: "Podcasts")
        pp.isPodcasts = true
        pp.isSmart = false
        pp.sortOrder = 1
        let sorted = podcastTracks.sorted { a, b in
            if a.album != b.album { return (a.album ?? "") < (b.album ?? "") }
            return (a.timeReleased ?? .distantPast) > (b.timeReleased ?? .distantPast)
        }
        pp.memberDBIDs = sorted.map(\.dbid)
        return pp
    }

    // MARK: - Artwork

    private func writeArtwork(device: IPodDevice, db: inout ITunesDatabase, trackIDByDBID: [UInt64: UUID], episodeIDByDBID: [UInt64: UUID],
                              libraryByID: [UUID: LibraryTrack], episodeByID: [UUID: (PodcastShow, PodcastEpisode)]) async throws {
        let formats = device.coverArtFormats
        let writer = IThumbWriter(artworkDir: device.artworkDir, formats: formats)
        let hasKeptUnownedTracks = db.tracks.contains { !trackIDByDBID.keys.contains($0.dbid) && !episodeIDByDBID.keys.contains($0.dbid) }
        let preserveExistingArtwork = (request.options.additiveOnly || hasKeptUnownedTracks) && FileManager.default.fileExists(atPath: device.artworkDBURL.path)
        let oldData = preserveExistingArtwork ? try Data(contentsOf: device.artworkDBURL) : nil
        let oldRecords = try oldData.map { try ExistingArtwork.records($0) } ?? []
        let preserved = Set(oldRecords.map(\.dbid))
        if !preserveExistingArtwork { try writer.removeExistingFiles() }
        defer { writer.finish() }
        var entries: [ArtworkEntry] = []
        var nextID = max(ArtworkDBWriter.firstImageID, (oldRecords.map(\.id).max() ?? 0) + 1)
        var sizeCache: [String: UInt32] = [:]

        var keyByIndex: [Int: String] = [:]
        var uniqueKeys: [String] = []
        var seen = Set<String>()
        for i in db.tracks.indices {
            let dbid = db.tracks[i].dbid
            if preserved.contains(dbid) { continue }
            var key: String? = nil
            if let tid = trackIDByDBID[dbid] { key = libraryByID[tid]?.artworkKey }
            else if let eid = episodeIDByDBID[dbid] { key = episodeByID[eid]?.0.artworkKey }
            guard let key else { continue }
            keyByIndex[i] = key
            if seen.insert(key).inserted { uniqueKeys.append(key) }
        }

        // Decoding and scaling are the slow part: done in parallel, one cover per core, in chunks so only
        // a few hundred rendered covers are held in memory before they are appended to the .ithmb files.
        var thumbsByKey: [String: [ThumbnailRef]] = [:]
        let media = request.media
        let artworkDir = request.artworkDir
        let workers = max(ProcessInfo.processInfo.activeProcessorCount, 1)
        let chunkSize = workers * 16
        var done = 0
        for chunkStart in stride(from: 0, to: uniqueKeys.count, by: chunkSize) {
            try checkCancelled()
            let chunk = Array(uniqueKeys[chunkStart..<min(chunkStart + chunkSize, uniqueKeys.count)])
            var rendered: [String: [IThumbWriter.Rendered]] = [:]
            await withTaskGroup(of: (String, [IThumbWriter.Rendered]?).self) { group in
                var next = 0
                func addNext() {
                    guard next < chunk.count else { return }
                    let key = chunk[next]
                    next += 1
                    group.addTask {
                        guard let image = media.decodeImage(at: artworkDir.appendingPathComponent("\(key).jpg")) else { return (key, nil) }
                        return (key, formats.map { IThumbWriter.render(image: image, format: $0) })
                    }
                }
                for _ in 0..<min(workers, chunk.count) { addNext() }
                for await (key, images) in group {
                    if let images { rendered[key] = images }
                    addNext()
                }
            }
            // Appended in a stable order so the .ithmb files come out the same on every run.
            for key in chunk {
                guard let images = rendered[key] else { continue }
                do {
                    thumbsByKey[key] = try writer.append(rendered: images, forKey: key)
                } catch {
                    note("Artwork failed for \(key): \(error.localizedDescription)")
                }
            }
            done += chunk.count
            report("Artwork", "\(done) of \(uniqueKeys.count) covers", fraction: Double(done) / Double(max(uniqueKeys.count, 1)))
        }

        for i in db.tracks.indices {
            if preserved.contains(db.tracks[i].dbid) { continue }
            guard let key = keyByIndex[i], let thumbs = thumbsByKey[key] else {
                if request.options.additiveOnly { continue }
                db.tracks[i].hasArtwork = 0x02
                db.tracks[i].mhiiLink = 0
                db.tracks[i].artworkCount = 0
                continue
            }
            let url = request.artworkDir.appendingPathComponent("\(key).jpg")
            let size = sizeCache[key] ?? UInt32((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            sizeCache[key] = size
            let imageID = nextID
            nextID += 1
            entries.append(ArtworkEntry(imageID: imageID, trackDBID: db.tracks[i].dbid, originalImageSize: size, thumbnails: thumbs))
            db.tracks[i].hasArtwork = 0x01
            db.tracks[i].artworkCount = 1
            db.tracks[i].artworkSize = size
            db.tracks[i].mhiiLink = imageID
        }
        writer.finish()
        var data = ArtworkDBWriter.write(entries: entries, formats: formats, tzOffset: db.tzOffset)
        if let oldData { data = try ExistingArtwork.merge(oldData, into: data) }
        try FileManager.default.createDirectory(at: device.artworkDir, withIntermediateDirectories: true)
        try FileOps.writeReplacing(data, to: device.artworkDBURL)
        note("Wrote artwork for \(entries.count) tracks (\(writer.uniqueImageCount) unique images).")
    }
}

extension SyncEngine {
    /// Rough count used only for the free-space check.
    fileprivate func estimatedPhotoCount() -> Int {
        guard let library = request.photoLibrary, library.isAuthorized else { return 0 }
        return library.estimatedCount(selection: request.photoSelection)
    }

    fileprivate func writePhotos(device: IPodDevice, tzOffset: Int32) throws -> Int {
        guard let library = request.photoLibrary else { return 0 }
        guard library.isAuthorized else {
            throw IPodDBError.unsupported("iPod Pro Max doesn't have permission to read your Photos library. Allow it in System Settings › Privacy & Security › Photos.")
        }
        report("Photos", "Exporting photos from the Photos app…", fraction: 0)
        let export = try library.export(selection: request.photoSelection, cacheDir: request.photoCacheDir) { done, total in
            if done % 5 == 0 { self.report("Photos", "Exporting \(done) of \(total)", fraction: total > 0 ? Double(done) / Double(total) * 0.5 : nil) }
        }
        let writer = PhotoDBWriter(mountPoint: device.mountPoint, formats: device.generation.photoFormats)
        let albums = export.albums.map { PhotoAlbumItem(name: $0.name, photoKeys: $0.photoKeys) }
        let media = request.media
        let count = try writer.write(photos: export.photos, albums: albums, tzOffset: tzOffset, decode: { media.decodeImage(at: $0) }) { done, total in
            if done % 5 == 0 { self.report("Photos", "Writing \(done) of \(total) to the iPod", fraction: total > 0 ? 0.5 + Double(done) / Double(total) * 0.5 : nil) }
        }
        library.pruneCache(request.photoCacheDir, keep: Set(export.photos.map(\.key)))
        note("Wrote \(count) photos in \(albums.count) album\(albums.count == 1 ? "" : "s")" + (export.failed > 0 ? " (\(export.failed) could not be exported)" : "") + ".")
        return count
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
