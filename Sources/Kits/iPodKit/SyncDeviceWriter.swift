//
//  SyncDeviceWriter.swift
//  iPod Pro Max
//
//  Rebuilds playlists, renders and merges artwork (.ithmb + ArtworkDB), exports photos,
//  and commits iTunesDB safely with backup and stale-database cleanup.
//

import Foundation
import LibraryKit

enum SyncDeviceWriter {
    /// Keeps copied media only once the final database references it, and never deletes files not copied by this run.
    struct MediaRecovery {
        private var allocated: [URL] = []
        private var referenced = Set<URL>()
        private var protectedPaths = Set<String>()
        private var databaseCommitted = false

        mutating func seedProtectedPaths(from db: ITunesDatabase, mountPoint: URL) {
            for track in db.tracks {
                if let url = track.fileURL(mountPoint: mountPoint) {
                    protectedPaths.insert(FileOps.canonicalPath(url).lowercased())
                }
            }
        }

        mutating func willCopy(to file: URL) { allocated.append(file) }
        mutating func didReference(_ file: URL) { referenced.insert(file) }
        fileprivate mutating func didCommit() { databaseCommitted = true }

        func cleanUp(device: IPodDevice) {
            let candidates = allocated.filter { !databaseCommitted || !referenced.contains($0) }
            guard !candidates.isEmpty else { return }
            // Re-read the committed iTunesDB on disk before deleting anything: if unreadable, leave files alone.
            guard let onDisk = try? device.readDatabase() else { return }
            let dbPaths = Set(onDisk.tracks.compactMap {
                $0.fileURL(mountPoint: device.mountPoint).map { FileOps.canonicalPath($0).lowercased() }
            })
            for file in candidates {
                let canonical = FileOps.canonicalPath(file).lowercased()
                guard !protectedPaths.contains(canonical), !dbPaths.contains(canonical) else { continue }
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    struct PlayCountsPending: Codable, Equatable {
        let playCountsSHA1: String
        let expectedDBSHA1: String
    }

    static func sha1Hex(_ data: Data) -> String {
        SHA1.hash(Array(data)).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Playlists

    static func rebuildPlaylists(
        request: SyncRequest,
        db: inout ITunesDatabase,
        record: inout DeviceSyncRecord,
        trackIDByDBID: [UInt64: UUID]
    ) {
        let ourPlaylistIDs = Set(record.playlistIDs.values)
        var kept = db.playlists.filter { $0.isMaster || (!ourPlaylistIDs.contains($0.id) && !$0.isPodcasts && !$0.isSmart) }
        if kept.first(where: { $0.isMaster }) == nil {
            var mpl = IPodPlaylist(name: request.device.volumeName)
            mpl.isMaster = true
            kept.insert(mpl, at: 0)
        }
        let existingPodcastPL = db.playlists.first { $0.isPodcasts }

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

        if let pp = podcastsPlaylist(for: db.tracks, existing: existingPodcastPL) { kept.append(pp) }
        db.playlists = kept
    }

    /// Only the Podcasts playlist, replaced in place (additive syncs leave every other playlist alone).
    static func refreshPodcastsPlaylist(db: inout ITunesDatabase) {
        let existing = db.playlists.first { $0.isPodcasts }
        guard let pp = podcastsPlaylist(for: db.tracks, existing: existing) else { return }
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

    static func writeArtwork(
        request: SyncRequest,
        db: inout ITunesDatabase,
        trackIDByDBID: [UInt64: UUID],
        episodeIDByDBID: [UInt64: UUID],
        libraryByID: [UUID: LibraryTrack],
        episodeByID: [UUID: (PodcastShow, PodcastEpisode)],
        checkCancelled: () throws -> Void,
        report: (String, String, Double?) -> Void,
        note: (String) -> Void
    ) async throws {
        let device = request.device
        let formats = device.coverArtFormats
        let writer = IThumbWriter(artworkDir: device.artworkDir, formats: formats)
        let hasKeptUnownedTracks = db.tracks.contains { !trackIDByDBID.keys.contains($0.dbid) && !episodeIDByDBID.keys.contains($0.dbid) }
        let preserveExistingArtwork = (request.options.additiveOnly || hasKeptUnownedTracks) && FileManager.default.fileExists(atPath: device.artworkDBURL.path)
        let oldData = preserveExistingArtwork ? try Data(contentsOf: device.artworkDBURL) : nil
        let oldRecords = try oldData.map { try ExistingArtwork.records($0) } ?? []
        let preserved = Set(oldRecords.map(\.dbid))
        if !preserveExistingArtwork { try writer.removeExistingFiles() }
        defer { writer.finish() }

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

        // Decoding and scaling run in parallel sized by activeProcessorCount, in chunks so
        // only a bounded batch of rendered covers stays in memory before appending to .ithmb.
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
            // Appended in deterministic order so .ithmb files stay byte-identical across runs.
            for key in chunk {
                guard let images = rendered[key] else { continue }
                do {
                    thumbsByKey[key] = try writer.append(rendered: images, forKey: key)
                } catch {
                    note("Artwork failed for \(key): \(error.localizedDescription)")
                }
            }
            done += chunk.count
            report("Artwork", "\(done) of \(uniqueKeys.count) covers", Double(done) / Double(max(uniqueKeys.count, 1)))
        }

        var entries: [ArtworkEntry] = []
        var nextID = max(ArtworkDBWriter.firstImageID, (oldRecords.map(\.id).max() ?? 0) + 1)
        var sizeCache: [String: UInt32] = [:]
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
        try checkCancelled()
        var data = ArtworkDBWriter.write(entries: entries, formats: formats, tzOffset: db.tzOffset)
        if let oldData { data = try ExistingArtwork.merge(oldData, into: data) }
        try FileManager.default.createDirectory(at: device.artworkDir, withIntermediateDirectories: true)
        try FileOps.writeReplacing(data, to: device.artworkDBURL)
        note("Wrote artwork for \(entries.count) tracks (\(writer.uniqueImageCount) unique images).")
    }

    // MARK: - Photos

    static func writePhotos(
        request: SyncRequest,
        tzOffset: Int32,
        report: @escaping @Sendable (String, String, Double?) -> Void,
        note: (String) -> Void
    ) throws -> Int {
        guard let library = request.photoLibrary else { return 0 }
        guard library.isAuthorized else {
            throw IPodDBError.unsupported("iPod Pro Max doesn't have permission to read your Photos library. Allow it in System Settings › Privacy & Security › Photos.")
        }
        let device = request.device
        report("Photos", "Exporting photos from the Photos app…", 0)
        let export = try library.export(selection: request.photoSelection, cacheDir: request.photoCacheDir) { done, total in
            if done % 5 == 0 { report("Photos", "Exporting \(done) of \(total)", total > 0 ? Double(done) / Double(total) * 0.5 : nil) }
        }
        let writer = PhotoDBWriter(mountPoint: device.mountPoint, formats: device.generation.photoFormats)
        let albums = export.albums.map { PhotoAlbumItem(name: $0.name, photoKeys: $0.photoKeys) }
        let media = request.media
        let count = try writer.write(photos: export.photos, albums: albums, tzOffset: tzOffset, decode: { media.decodeImage(at: $0) }) { done, total in
            if done % 5 == 0 { report("Photos", "Writing \(done) of \(total) to the iPod", total > 0 ? 0.5 + Double(done) / Double(total) * 0.5 : nil) }
        }
        library.pruneCache(request.photoCacheDir, keep: Set(export.photos.map(\.key)))
        note("Wrote \(count) photos in \(albums.count) album\(albums.count == 1 ? "" : "s")" + (export.failed > 0 ? " (\(export.failed) could not be exported)" : "") + ".")
        return count
    }

    // MARK: - Final Database Commit

    static func commitDatabase(
        request: SyncRequest,
        rules: DeviceTagRules,
        db: inout ITunesDatabase,
        recovery: inout MediaRecovery,
        markRecoveryCommitted: Bool = true,
        playCountsPendingHash: String? = nil,
        note: (String) -> Void
    ) throws {
        let device = request.device
        let fm = FileManager.default
        // Once files are on the device we still write the database so it stays consistent.
        if request.options.additiveOnly { try DeviceDataFolder(mountPoint: device.mountPoint).requireAvailableStorage() }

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
        // Record the Play Counts hash alongside the expected new iTunesDB hash before replacing iTunesDB,
        // so a crash between iTunesDB replacement and Play Counts deletion never replays stale counts.
        if let playCountsPendingHash {
            let pending = PlayCountsPending(playCountsSHA1: playCountsPendingHash, expectedDBSHA1: sha1Hex(output.data))
            if let encoded = try? JSONEncoder().encode(pending) {
                try FileOps.writeReplacing(encoded, to: device.playCountsPendingURL)
            }
        }
        try FileOps.writeReplacing(output.data, to: device.iTunesDBURL)
        if markRecoveryCommitted {
            recovery.didCommit()
        }
        if playCountsPendingHash != nil {
            try? fm.removeItem(at: device.playCountsURL)
            try? fm.removeItem(at: device.playCountsPendingURL)
        }

        // Old-style extra files that would confuse the firmware if left stale.
        for stale in ["iTunesDB.ext", "iTunesCDB"] {
            let u = device.iTunesDir.appendingPathComponent(stale)
            if fm.fileExists(atPath: u.path) { try? fm.removeItem(at: u) }
        }
        note("Wrote iTunesDB (\(output.data.count) bytes, \(db.tracks.count) tracks, \(db.playlists.count) playlists).")
    }
}
