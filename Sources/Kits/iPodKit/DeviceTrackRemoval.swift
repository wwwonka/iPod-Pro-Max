import Foundation
import LibraryKit

/// Songs on the iPod, as its Music tab lists them, and their removal straight from the device:
/// no sync, no library. Platform-neutral; callers run it off the main thread.
public enum DeviceTrackRemoval {
    /// The music tracks in the iPod database: no podcasts, videos or audiobooks.
    public static func musicTracks(in db: ITunesDatabase) -> [IPodTrack] {
        db.tracks.filter { isMusic($0) }
    }

    /// The kinds of tracks the iPod page lists in its own tab.
    public enum Kind: Sendable { case music, podcasts, audiobooks, videos }

    public static func tracks(in db: ITunesDatabase, kind: Kind) -> [IPodTrack] {
        let video = IPodMediaType.movie | IPodMediaType.musicVideo | IPodMediaType.tvShow
        switch kind {
        case .music: return db.tracks.filter { isMusic($0) }
        case .podcasts: return db.tracks.filter { $0.isPodcast }
        case .audiobooks: return db.tracks.filter { !$0.isPodcast && $0.mediaType & IPodMediaType.audiobook != 0 }
        case .videos: return db.tracks.filter { !$0.isPodcast && $0.mediaType & video != 0 }
        }
    }

    public static func isMusic(_ t: IPodTrack) -> Bool {
        let video = IPodMediaType.movie | IPodMediaType.musicVideo | IPodMediaType.tvShow
        return !t.isPodcast && t.mediaType & video == 0 && t.mediaType & IPodMediaType.audiobook == 0
    }

    /// Deletes these tracks' files, takes them out of the database and its playlists, and writes
    /// the database back. The Play Counts file and the transfer manifest are trimmed the same way,
    /// so play statistics stay attached to the right songs. Returns how many tracks were removed.
    @discardableResult
    public static func remove(dbids: Set<UInt64>, from device: IPodDevice) throws -> Int {
        guard !dbids.isEmpty else { return 0 }
        let fm = FileManager.default
        var db = try device.readDatabase()
        let removedIndices = Set(db.tracks.indices.filter { dbids.contains(db.tracks[$0].dbid) })
        guard !removedIndices.isEmpty else { return 0 }

        let removedFiles = removedIndices.compactMap { db.tracks[$0].fileURL(mountPoint: device.mountPoint) }
        let playCounts = try? Data(contentsOf: device.playCountsURL)

        // The database goes first: if writing it fails, the iPod is left exactly as it was.
        db.tracks.removeAll { dbids.contains($0.dbid) }
        for i in db.playlists.indices { db.playlists[i].memberDBIDs.removeAll { dbids.contains($0) } }
        let output = try ITunesDBWriter(database: db, checksum: device.checksumType, firewireID: device.firewireIDBytes,
                                   artistAlbumsByYear: DeviceTagRules.stored(atMountPoint: device.mountPoint).artistAlbumsByYear).write()
        try FileOps.writeReplacing(output.data, to: device.iTunesDBURL)
        for stale in ["iTunesDB.ext", "iTunesCDB"] {
            let u = device.iTunesDir.appendingPathComponent(stale)
            if fm.fileExists(atPath: u.path) { try? fm.removeItem(at: u) }
        }

        // Play Counts entries follow the database's track order: drop the same positions. If that
        // fails, drop the file rather than credit plays to the wrong songs.
        if let playCounts, !playCounts.isEmpty {
            let trimmed = trimPlayCounts(playCounts, removing: removedIndices)
            let written = trimmed.map { (try? FileOps.writeReplacing($0, to: device.playCountsURL)) != nil } ?? false
            if !written { try? fm.removeItem(at: device.playCountsURL) }
        }
        for url in removedFiles where fm.fileExists(atPath: url.path) { try? fm.removeItem(at: url) }

        let folder = DeviceDataFolder(mountPoint: device.mountPoint)
        if var manifest = folder.read(TransferManifest.self, from: "manifest.json") {
            manifest.tracks.removeAll { dbids.contains($0.dbid) }
            try? folder.write(manifest, to: "manifest.json")
        }
        return removedIndices.count
    }

    /// The Play Counts file without the entries at `indices`; nil when its header can't be read.
    static func trimPlayCounts(_ data: Data, removing indices: Set<Int>) -> Data? {
        let r = ByteReader(data)
        guard r.hasHeader("mhdp", at: 0) else { return nil }
        let headerLength = Int(r.u32(4)), entryLength = Int(r.u32(8)), count = Int(r.u32(12))
        guard headerLength >= 0x60, entryLength >= 0x0C, headerLength + count * entryLength <= data.count else { return nil }
        var out = Data(data.prefix(headerLength))
        var kept: UInt32 = 0
        for i in 0..<count where !indices.contains(i) {
            let start = data.startIndex + headerLength + i * entryLength
            out.append(data[start..<start + entryLength])
            kept += 1
        }
        withUnsafeBytes(of: kept.littleEndian) { out.replaceSubrange(12..<16, with: $0) }
        return out
    }
}
