//
//  SyncTransfer.swift
//  iPod Pro Max
//
//  Handles track removal, transcoding/lyrics-preparation/copying into iPod_Control/Music,
//  audiobook merging, and metadata updates on the iPod database.
//

import Foundation
import LibraryKit

struct SyncTransfer {
    let request: SyncRequest
    let rules: DeviceTagRules
    let musicFolderRoundRobin: RoundRobin
    let checkCancelled: @Sendable () throws -> Void
    let report: @Sendable (SyncProgress) -> Void
    let note: (String) -> Void
    // MARK: - Audiobook merging

    /// Multi-file audiobooks don't play well as separate iPod tracks (one bookmark per chapter, no
    /// continuous playback, no real chapter navigation). For any book with more than one chapter file,
    /// this merges them into one cached .m4b with real chapter markers and returns a single synthetic
    /// track for it so the rest of the pipeline treats it like any other single-file track.
    static func resolveAudiobookTracks(
        _ tracks: [LibraryTrack],
        transcodeDir: URL,
        media: any SyncMediaServices,
        note: (String) -> Void
    ) async -> [LibraryTrack] {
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
                resolved.append(try await mergedAudiobookTrack(chapters: sorted, transcodeDir: transcodeDir, media: media))
            } catch {
                note("Couldn't merge “\(sorted.first?.album ?? "audiobook")” into one file (\(error.localizedDescription)); syncing its chapters separately instead.")
                resolved.append(contentsOf: sorted)
            }
        }
        return others + resolved
    }

    private static func mergedAudiobookTrack(
        chapters: [LibraryTrack],
        transcodeDir: URL,
        media: any SyncMediaServices
    ) async throws -> LibraryTrack {
        let first = chapters[0]
        let cacheDir = transcodeDir.appendingPathComponent("Audiobooks", isDirectory: true)
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        let dest = cacheDir.appendingPathComponent("\(first.id.uuidString).m4b")

        let newestSource = chapters.compactMap { try? $0.url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }.max() ?? .distantFuture
        let cacheDate = try? dest.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        if cacheDate == nil || cacheDate! < newestSource {
            try await media.mergeAudiobook(chapters: chapters.map { AudiobookChapter(title: $0.title, url: $0.url, durationMs: $0.durationMs) }, to: dest)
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

    // MARK: - Removal

    static func removeTracks(
        _ removals: [IPodTrack],
        request: SyncRequest,
        rules: DeviceTagRules,
        db: inout ITunesDatabase,
        record: inout DeviceSyncRecord,
        result: inout SyncResult,
        recovery: inout SyncDeviceWriter.MediaRecovery,
        pendingPlayCountsHash: inout String?,
        checkCancelled: () throws -> Void,
        report: (String, String, Double?) -> Void,
        note: (String) -> Void
    ) throws {
        guard !removals.isEmpty else { return }
        let fm = FileManager.default
        let device = request.device
        report("Removing", "Removing \(removals.count) item\(removals.count == 1 ? "" : "s")…", 0)
        try checkCancelled()

        let removedIDs = Set(removals.map(\.dbid))
        db.tracks.removeAll { removedIDs.contains($0.dbid) }
        for i in db.playlists.indices { db.playlists[i].memberDBIDs.removeAll { removedIDs.contains($0) } }
        record.trackDBIDs = record.trackDBIDs.filter { !removedIDs.contains($0.value) }
        record.episodeDBIDs = record.episodeDBIDs.filter { !removedIDs.contains($0.value) }

        // Commit the intermediate iTunesDB before deleting any file on disk, so cancelling or failing
        // during deletion or copying never leaves iTunesDB pointing at a deleted song.
        try SyncDeviceWriter.commitDatabase(
            request: request,
            rules: rules,
            db: &db,
            recovery: &recovery,
            markRecoveryCommitted: false,
            playCountsPendingHash: pendingPlayCountsHash,
            note: note
        )
        pendingPlayCountsHash = nil

        // Once started, finishes even if cancelled: a file left here would be listed nowhere, so no
        // later sync could tell it from a file the user put there.
        let listed = Set(db.tracks.compactMap {
            $0.fileURL(mountPoint: device.mountPoint).map { FileOps.canonicalPath($0).lowercased() }
        })
        for (i, t) in removals.enumerated() {
            if let url = t.fileURL(mountPoint: device.mountPoint), !listed.contains(FileOps.canonicalPath(url).lowercased()) {
                try? fm.removeItem(at: url)
            }
            report("Removing", t.title ?? "", Double(i + 1) / Double(removals.count))
        }
        result.removed = removals.count
        try checkCancelled()
    }

    // MARK: - Copying & Transcoding

    func copyAdditions(
        _ additions: [SyncPlan.Addition],
        bytesNeeded: Int64,
        db: inout ITunesDatabase,
        record: inout DeviceSyncRecord,
        result: inout SyncResult,
        trackIDByDBID: inout [UInt64: UUID],
        episodeIDByDBID: inout [UInt64: UUID],
        recovery: inout SyncDeviceWriter.MediaRecovery
    ) async throws {
        let fm = FileManager.default
        let device = request.device
        try ensureMusicFolders(device: device)
        let folderCount = device.musicFolderCount()
        let totalCount = additions.count
        var copied: Int64 = 0
        let existingPaths = Set(db.tracks.compactMap {
            $0.fileURL(mountPoint: device.mountPoint).map { FileOps.canonicalPath($0).lowercased() }
        })

        for (i, add) in additions.enumerated() {
            try checkCancelled()
            let name: String
            switch add.media {
            case .track(let track): name = track.title
            case .episode(_, let episode): name = episode.title
            }
            report(SyncProgress(
                phase: "Copying",
                detail: "\(i + 1) of \(totalCount): \(name)",
                fraction: bytesNeeded > 0 ? Double(copied) / Double(bytesNeeded) : nil,
                item: i + 1,
                itemCount: totalCount,
                itemName: name
            ))
            do {
                var source = add.source
                var ext = source.pathExtension.lowercased()
                /// A copy made only for this transfer, deleted once it is on the iPod.
                var temporarySource: URL?
                defer { if let temporarySource { try? fm.removeItem(at: temporarySource) } }

                if case .track(let t) = add.media, t.isVideo {
                    let base = bytesNeeded > 0 ? Double(copied) / Double(bytesNeeded) : 0
                    let share = bytesNeeded > 0 ? Double(add.estimatedSize) / Double(bytesNeeded) : 0
                    let label = "\(i + 1) of \(totalCount): \(name)"
                    let handler = report
                    source = try await request.media.cachedIPodVideo(for: t, cacheDir: request.transcodeDir) { f in
                        handler(SyncProgress(
                            phase: "Converting video",
                            detail: "\(label) — \(Int(f * 100))%",
                            fraction: base + share * f,
                            item: i + 1,
                            itemCount: totalCount,
                            itemName: name
                        ))
                    }
                    ext = "m4v"
                } else if case .track(let t) = add.media, t.needsTranscode {
                    report(SyncProgress(
                        phase: "Converting",
                        detail: "\(i + 1) of \(totalCount): \(name)",
                        fraction: bytesNeeded > 0 ? Double(copied) / Double(bytesNeeded) : nil,
                        item: i + 1,
                        itemCount: totalCount,
                        itemName: name
                    ))
                    source = try await request.media.cachedAAC(for: t, cacheDir: request.transcodeDir)
                    ext = "m4a"
                } else if case .track(let t) = add.media, t.hasLyrics, ext == "mp3" {
                    // The classic's Lyrics screen only reads plain-text ID3v2.3 USLT; rewrite v2.4 and strip LRC tags cleanly.
                    let dest = request.transcodeDir.appendingPathComponent("Lyrics").appendingPathComponent("\(t.id.uuidString).mp3")
                    if let fixed = try LyricsTagFixup.ensureID3v23(for: source, destination: dest) {
                        source = fixed
                        note("Prepared plain ID3v2.3 lyrics for iPod: \(name)")
                    }
                    record.lyricsFixedDates[t.id] = t.dateModified ?? Date()
                } else if case .track(let t) = add.media, ext == "mp3" {
                    // An empty/instrumental lyrics frame makes the iPod show "Lyrics not available": copy without it.
                    let dest = fm.temporaryDirectory.appendingPathComponent("ippm-lyrics-\(UUID().uuidString).mp3")
                    if let cleaned = try LyricsTagFixup.withoutLyrics(for: source, destination: dest) {
                        source = cleaned
                        temporarySource = cleaned
                    }
                    record.lyricsFixedDates[t.id] = t.dateModified ?? Date()
                }

                try checkCancelled()
                let (ipodPath, destURL) = try allocateDestination(
                    device: device,
                    folderCount: folderCount,
                    ext: ext,
                    roundRobin: musicFolderRoundRobin,
                    excludingPaths: existingPaths
                )
                recovery.willCopy(to: destURL)
                try fm.copyItem(at: source, to: destURL)
                let realSize = (try? destURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) } ?? add.estimatedSize
                copied += add.estimatedSize
                result.bytesCopied += realSize

                var track: IPodTrack
                switch add.media {
                case .track(let t):
                    track = Self.makeTrack(from: t, ipodPath: ipodPath, fileSize: UInt32(clamping: realSize), extOnDevice: ext, groupByAlbumArtist: request.options.useAlbumArtistForGrouping, rules: rules)
                    if let reserved = record.trackDBIDs[t.id] { track.dbid = reserved }
                    record.trackDBIDs[t.id] = track.dbid
                    trackIDByDBID[track.dbid] = t.id
                case .episode(let show, let ep):
                    track = Self.makeTrack(show: show, episode: ep, ipodPath: ipodPath, fileSize: UInt32(clamping: realSize), extOnDevice: ext)
                    if let reserved = record.episodeDBIDs[ep.id] { track.dbid = reserved }
                    record.episodeDBIDs[ep.id] = track.dbid
                    episodeIDByDBID[track.dbid] = ep.id
                }

                if request.options.additiveOnly { db.tracks.removeAll { $0.dbid == track.dbid } }
                db.tracks.append(track)
                recovery.didReference(destURL)
                result.added += 1
            } catch let e as SyncError {
                throw e
            } catch {
                result.failed.append("\(name): \(error.localizedDescription)")
                note("Failed: \(name) — \(error.localizedDescription)")
            }
        }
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

    private func allocateDestination(
        device: IPodDevice,
        folderCount: Int,
        ext: String,
        roundRobin: RoundRobin,
        excludingPaths: Set<String>
    ) throws -> (ipodPath: String, url: URL) {
        let count = max(folderCount, 1)
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        for _ in 0..<64 {
            let folder = String(format: "F%02d", roundRobin.next(modulo: count))
            let name = String((0..<4).map { _ in letters.randomElement()! }) + "." + ext
            let url = device.musicDir.appendingPathComponent(folder).appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: url.path)
                && !excludingPaths.contains(FileOps.canonicalPath(url).lowercased()) {
                return (":iPod_Control:Music:\(folder):\(name)", url)
            }
        }
        throw SyncError.writeFailed("Couldn't find a free file name on the iPod.")
    }

    // MARK: - Metadata Refresh & Track Construction

    static func refreshMetadata(
        request: SyncRequest,
        rules: DeviceTagRules,
        db: inout ITunesDatabase,
        record: inout DeviceSyncRecord,
        trackIDByDBID: [UInt64: UUID],
        episodeIDByDBID: [UInt64: UUID],
        libraryByID: [UUID: LibraryTrack],
        episodeByID: [UUID: (PodcastShow, PodcastEpisode)]
    ) {
        let fm = FileManager.default
        let device = request.device
        for i in db.tracks.indices {
            let dbid = db.tracks[i].dbid
            if let tid = trackIDByDBID[dbid], let lt = libraryByID[tid] {
                applyMutableFields(of: lt, to: &db.tracks[i], groupByAlbumArtist: request.options.useAlbumArtistForGrouping, rules: rules, keepZeroRating: true)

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
    }

    private static func applyMutableFields(
        of t: LibraryTrack,
        to track: inout IPodTrack,
        groupByAlbumArtist: Bool,
        rules: DeviceTagRules,
        keepZeroRating: Bool
    ) {
        let fields = DeviceTrackFields.make(for: t, groupByAlbumArtist: groupByAlbumArtist, rules: rules)
        track.title = t.title
        track.artist = fields.artist
        track.album = fields.album
        track.albumArtist = fields.albumArtist
        track.genre = fields.genre
        track.composer = fields.composer
        track.section = t.resolvedSection
        track.year = UInt32(max(t.year, 0))
        track.trackNumber = UInt32(max(t.trackNumber, 0))
        track.trackCount = UInt32(max(t.trackCount, 0))
        track.discNumber = UInt32(max(t.discNumber, 0))
        track.discCount = UInt32(max(t.discCount, 0))
        track.compilation = fields.compilation ? 1 : 0
        track.lyricsFlag = t.hasLyrics ? 1 : 0
        track.sortArtist = fields.sortArtist
        track.sortAlbumArtist = fields.sortAlbumArtist
        track.sortAlbum = nil
        if keepZeroRating {
            if t.rating > 0 { track.rating = UInt8(t.rating * 20) }
        } else {
            track.rating = UInt8(min(max(t.rating, 0), 5) * 20)
        }
    }

    private static func makeTrack(
        from t: LibraryTrack,
        ipodPath: String,
        fileSize: UInt32,
        extOnDevice: String,
        groupByAlbumArtist: Bool,
        rules: DeviceTagRules
    ) -> IPodTrack {
        if t.isVideo { return makeVideoTrack(from: t, ipodPath: ipodPath, fileSize: fileSize) }
        var track = IPodTrack(dbid: IPodTrack.randomDBID())
        let info = IPodFileType.info(forExtension: extOnDevice, isLossless: t.isLossless && !t.needsTranscode)
        // Various-artist albums otherwise fragment Artists/Cover Flow; DeviceTrackFields groups cleanly.
        applyMutableFields(of: t, to: &track, groupByAlbumArtist: groupByAlbumArtist, rules: rules, keepZeroRating: false)
        track.comment = t.comment
        track.grouping = t.grouping
        track.ipodPath = ipodPath
        track.filetypeDescription = info.description
        track.filetypeMarker = info.marker
        track.type1 = 0
        track.type2 = info.type2
        track.unk144 = info.unk144
        track.unk126 = info.unk126
        track.timeModified = t.dateModified ?? Date()
        track.timeAdded = Date()
        track.timePlayed = t.lastPlayed
        track.fileSize = fileSize
        track.durationMs = UInt32(max(t.durationMs, 0))
        track.bitrate = UInt32(max(t.needsTranscode ? 256 : t.bitrate, 0))
        track.sampleRate = UInt32(max(t.sampleRate, 8000))
        track.playCount = UInt32(max(t.playCount, 0))
        track.playCount2 = track.playCount
        track.bpm = UInt16(clamping: max(t.bpm, 0))
        track.mediaType = IPodMediaType.audio
        track.markUnplayed = 0x01
        track.hasArtwork = 0x02
        if t.isAudiobook {
            track.mediaType = IPodMediaType.audiobook
            track.rememberPlaybackPosition = 1
            // Mirror podcast flags: skip in Shuffle, and flag4 alongside remember-position.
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

    private static func makeVideoTrack(from t: LibraryTrack, ipodPath: String, fileSize: UInt32) -> IPodTrack {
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

    private static func makeTrack(show: PodcastShow, episode ep: PodcastEpisode, ipodPath: String, fileSize: UInt32, extOnDevice: String) -> IPodTrack {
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
}
