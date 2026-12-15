import Foundation
import iPodKit
import LibraryKit

public enum PortableMusicTransfer {
    public struct Prepared {
        public var request: SyncRequest
        public var manifest: TransferManifest
        public var reused: Int
        /// Runs the engine even with no song or episode to copy (photos).
        public var alwaysRuns = false
        public var isMirrorSync = false
    }

    public static func prepare(tracks allTracks: [LibraryTrack], device: IPodDevice, store: PortableLibraryStore, catalog preparedCatalog: SyncSelectionCatalog? = nil, albumArtistGrouping: Bool = true) async throws -> Prepared {
        // A multi-file audiobook reaches the iPod as one merged file under its first chapter: that chapter
        // stands for the book here, and the others only follow it (they are not fingerprinted, which
        // would read gigabytes for nothing).
        var followers: [UUID: [LibraryTrack]] = [:]
        var followerIDs = Set<UUID>()
        for book in AudiobookScanner.bookGroups(allTracks) where book.count > 1 {
            followers[book[0].id] = Array(book.dropFirst())
            followerIDs.formUnion(book.dropFirst().map(\.id))
        }
        let tracks = allTracks.filter { !followerIDs.contains($0.id) }
        let folder = DeviceDataFolder(mountPoint: device.mountPoint)
        try folder.requireAvailableStorage()
        var manifest = try folder.readChecked(TransferManifest.self, from: "manifest.json") ?? TransferManifest()
        guard manifest.version == 1 else { throw IPodDBError.unsupported("Unsupported manifest.json version") }
        let originalManifest = manifest
        let catalog: SyncSelectionCatalog
        if let preparedCatalog { catalog = preparedCatalog }
        else { catalog = await SyncSelectionCatalog.prepare(tracks: tracks, store: store) }
        var indexByFingerprint = Dictionary(manifest.tracks.enumerated().map { ($0.element.fingerprint, $0.offset) }, uniquingKeysWith: { a, _ in a })
        let db = try device.readDatabase()
        let present = Set(db.tracks.filter { $0.fileURL(mountPoint: device.mountPoint).map { FileManager.default.fileExists(atPath: $0.path) } ?? false }.map(\.dbid))
        let hashes = try await computeFingerprints(for: tracks)
        var record = DeviceSyncRecord(deviceID: device.id, deviceName: device.volumeName)
        var additions: [LibraryTrack] = []; var reused = 0
        var scheduled = Set<UInt64>()
        for track in tracks {
            guard let hash = hashes[track.id] else { continue }
            let reference = store.hostID + ":" + track.id.uuidString
            if let i = indexByFingerprint[hash.file] {
                if manifest.tracks[i].audioFingerprint == nil {
                    manifest.tracks[i].audioFingerprint = hash.audio
                }
                if !manifest.tracks[i].references.contains(reference) { manifest.tracks[i].references.append(reference) }
                record.trackDBIDs[track.id] = manifest.tracks[i].dbid
                if present.contains(manifest.tracks[i].dbid) { reused += 1; continue }
                // A pending transfer from an interrupted run reuses its reserved DBID.
            } else {
                let dbid = IPodTrack.randomDBID()
                indexByFingerprint[hash.file] = manifest.tracks.count
                let (relative, rootID) = catalog.location(for: track.id)
                manifest.tracks.append(.init(dbid: dbid, owner: store.hostID, sourceID: track.id, fingerprint: hash.file, audioFingerprint: hash.audio, references: [reference], relativePath: relative, sourceRootID: rootID))
                record.trackDBIDs[track.id] = dbid
            }
            if let dbid = record.trackDBIDs[track.id], scheduled.insert(dbid).inserted { additions.append(track); additions.append(contentsOf: followers[track.id] ?? []) }
            else { reused += 1 }
        }
        // Durable intent makes a crash between iTunesDB publication and manifest publication recoverable.
        if manifest != originalManifest { try folder.requireAvailableStorage(); try folder.write(manifest, to: "manifest.json") }
        var options = SyncOptions()
        options.additiveOnly = true; options.removeUnknownTracks = false
        options.syncPhotos = false; options.syncPodcasts = false
        options.writeArtwork = store.data.read(PortableSettings.self, from: "settings.json")?.syncArtwork ?? true
        options.useAlbumArtistForGrouping = albumArtistGrouping
        let request = SyncRequest(device: device, record: record, tracks: additions, playlists: [], shows: [],
            artworkDir: store.artwork, transcodeDir: store.transcodes, photoCacheDir: store.hostFolder.url.appendingPathComponent("PhotoCache"),
            photoSelection: PhotoSelection(), options: options, media: MediaServices())
        return Prepared(request: request, manifest: manifest, reused: reused)
    }

    /// Standalone callers without an open library prepare the same indexes once for this run.
    public static func prepareMirror(
        allTracks: [LibraryTrack],
        playlists: [LibraryPlaylist],
        shows: [PodcastShow] = [],
        photoSelection: PhotoSelection = PhotoSelection(),
        photoLibrary: (any PhotoLibrarySource)? = nil,
        device: IPodDevice,
        store: PortableLibraryStore,
        syncSelection: SyncSelectionDocument,
        manualSyncSelection: Bool,
        syncAllMusic: Bool = true,
        selectedPlaylistIDs: Set<String> = [],
        syncPodcasts: Bool = true,
        syncVideos: Bool = true,
        syncAudiobooks: Bool = true,
        syncPhotos: Bool = true,
        removeUnknownTracks: Bool = false,
        albumArtistGrouping: Bool = true,
        writeArtwork: Bool? = nil
    ) async throws -> Prepared {
        let catalog = await SyncSelectionCatalog.prepare(tracks: allTracks, store: store)
        let index = SyncSelectionRules.Index(document: syncSelection, manual: manualSyncSelection)
        return try await prepareMirror(allTracks: allTracks, playlists: playlists, shows: shows,
            photoSelection: photoSelection, photoLibrary: photoLibrary, device: device, store: store,
            preparedSelection: (catalog, index), syncAllMusic: syncAllMusic, selectedPlaylistIDs: selectedPlaylistIDs,
            syncPodcasts: syncPodcasts, syncVideos: syncVideos, syncAudiobooks: syncAudiobooks,
            syncPhotos: syncPhotos, removeUnknownTracks: removeUnknownTracks,
            albumArtistGrouping: albumArtistGrouping, writeArtwork: writeArtwork)
    }

    /// Full mirror sync for an iPod (ADR 0010): syncs the device's Sync selection, playlists,
    /// podcasts, videos, audiobooks and photos while preserving tracks owned by other hosts unless
    /// `removeUnknownTracks` is enabled.
    public static func prepareMirror(
        allTracks: [LibraryTrack],
        playlists: [LibraryPlaylist],
        shows: [PodcastShow] = [],
        photoSelection: PhotoSelection = PhotoSelection(),
        photoLibrary: (any PhotoLibrarySource)? = nil,
        device: IPodDevice,
        store: PortableLibraryStore,
        preparedSelection: (SyncSelectionCatalog, SyncSelectionRules.Index),
        syncAllMusic: Bool = true,
        selectedPlaylistIDs: Set<String> = [],
        syncPodcasts: Bool = true,
        syncVideos: Bool = true,
        syncAudiobooks: Bool = true,
        syncPhotos: Bool = true,
        removeUnknownTracks: Bool = false,
        albumArtistGrouping: Bool = true,
        writeArtwork: Bool? = nil
    ) async throws -> Prepared {
        let folder = DeviceDataFolder(mountPoint: device.mountPoint)
        try folder.requireAvailableStorage()
        var manifest = try folder.readChecked(TransferManifest.self, from: "manifest.json") ?? TransferManifest()
        guard manifest.version == 1 else { throw IPodDBError.unsupported("Unsupported manifest.json version") }
        let originalManifest = manifest

        let (catalog, selectionIndex) = preparedSelection
        let allowedPlaylistTrackIDs: Set<UUID>? = syncAllMusic ? nil : Set(
            playlists.filter { !$0.isFolder && selectedPlaylistIDs.contains($0.id.uuidString) }.flatMap(\.trackIDs)
        )

        var desiredTracks: [LibraryTrack] = []
        for track in allTracks {
            switch track.mediaKind {
            case .song:
                guard catalog.isIncluded(track.id, in: selectionIndex) else { continue }
                if let allowed = allowedPlaylistTrackIDs, !allowed.contains(track.id) { continue }
                desiredTracks.append(track)
            case .audiobook:
                if syncAudiobooks { desiredTracks.append(track) }
            case .podcast:
                if syncPodcasts { desiredTracks.append(track) }
            case .video:
                if syncVideos { desiredTracks.append(track) }
            }
        }

        var followers: [UUID: [LibraryTrack]] = [:]
        var followerIDs = Set<UUID>()
        for book in AudiobookScanner.bookGroups(desiredTracks) where book.count > 1 {
            followers[book[0].id] = Array(book.dropFirst())
            followerIDs.formUnion(book.dropFirst().map(\.id))
        }
        let primaryDesired = desiredTracks.filter { !followerIDs.contains($0.id) }

        let db = try device.readDatabase()
        let present = Set(db.tracks.filter { $0.fileURL(mountPoint: device.mountPoint).map { FileManager.default.fileExists(atPath: $0.path) } ?? false }.map(\.dbid))
        let hashes = try await computeFingerprints(for: primaryDesired)

        var ownedBySourceID: [UUID: Int] = [:]
        var ownedByAudio: [String: Int] = [:]
        var byStrictFingerprint: [String: Int] = [:]
        var anyByAudio: [String: Int] = [:]
        for (idx, entry) in manifest.tracks.enumerated() {
            if entry.owner == store.hostID {
                ownedBySourceID[entry.sourceID] = idx
                if let audio = entry.audioFingerprint { ownedByAudio[audio] = idx }
            }
            if byStrictFingerprint[entry.fingerprint] == nil { byStrictFingerprint[entry.fingerprint] = idx }
            if let audio = entry.audioFingerprint, anyByAudio[audio] == nil { anyByAudio[audio] = idx }
        }

        var record = DeviceSyncRecord(deviceID: device.id, deviceName: device.volumeName)
        record.syncAllMusic = syncAllMusic
        record.selectedPlaylistIDs = Set(selectedPlaylistIDs.compactMap(UUID.init(uuidString:)))
        record.syncPodcasts = syncPodcasts
        record.syncVideos = syncVideos
        record.syncAudiobooks = syncAudiobooks
        record.syncPhotos = syncPhotos
        record.removeUnknownTracks = removeUnknownTracks
        record.useAlbumArtistForGrouping = albumArtistGrouping
        if let savedPlaylists = manifest.playlists {
            for entry in savedPlaylists where entry.owner == store.hostID {
                record.playlistIDs[entry.sourceID] = entry.id
            }
        }

        var desiredPrimary: [LibraryTrack] = []
        var desiredTrackIDs = Set<UUID>()
        var desiredDBIDs = Set<UInt64>()
        var reused = 0

        for track in primaryDesired {
            guard let hash = hashes[track.id] else { continue }
            let reference = store.hostID + ":" + track.id.uuidString

            if let idx = ownedByAudio[hash.audio] ?? ownedBySourceID[track.id] {
                let dbid = manifest.tracks[idx].dbid
                manifest.tracks[idx].sourceID = track.id
                manifest.tracks[idx].fingerprint = hash.file
                manifest.tracks[idx].audioFingerprint = hash.audio
                if !manifest.tracks[idx].references.contains(reference) {
                    manifest.tracks[idx].references.append(reference)
                }
                record.trackDBIDs[track.id] = dbid
                desiredTrackIDs.insert(track.id)
                desiredDBIDs.insert(dbid)
                desiredPrimary.append(track)
                desiredPrimary.append(contentsOf: followers[track.id] ?? [])
                if present.contains(dbid) { reused += 1 }
            } else if let idx = byStrictFingerprint[hash.file] ?? anyByAudio[hash.audio] {
                let dbid = manifest.tracks[idx].dbid
                if manifest.tracks[idx].audioFingerprint == nil {
                    manifest.tracks[idx].audioFingerprint = hash.audio
                }
                if !manifest.tracks[idx].references.contains(reference) {
                    manifest.tracks[idx].references.append(reference)
                }
                record.trackDBIDs[track.id] = dbid
                desiredTrackIDs.insert(track.id)
                desiredDBIDs.insert(dbid)
                desiredPrimary.append(track)
                desiredPrimary.append(contentsOf: followers[track.id] ?? [])
                if present.contains(dbid) { reused += 1 }
            } else {
                let dbid = IPodTrack.randomDBID()
                let (relative, rootID) = catalog.location(for: track.id)
                let newEntry = TransferManifest.Entry(
                    dbid: dbid,
                    owner: store.hostID,
                    sourceID: track.id,
                    fingerprint: hash.file,
                    audioFingerprint: hash.audio,
                    references: [reference],
                    relativePath: relative,
                    sourceRootID: rootID
                )
                let newIdx = manifest.tracks.count
                manifest.tracks.append(newEntry)
                ownedBySourceID[track.id] = newIdx
                ownedByAudio[hash.audio] = newIdx
                byStrictFingerprint[hash.file] = newIdx
                anyByAudio[hash.audio] = newIdx
                record.trackDBIDs[track.id] = dbid
                desiredTrackIDs.insert(track.id)
                desiredDBIDs.insert(dbid)
                desiredPrimary.append(track)
                desiredPrimary.append(contentsOf: followers[track.id] ?? [])
            }
        }

        // Keep new reservations durable before copying, but do not strip deselected host references
        // on disk until `commitManifest` runs after the matching database has committed.
        let preSyncManifest = manifest

        // Owned tracks that were deselected belong to this host's `ourDBIDs` so SyncEngine removes them,
        // unless another host also references the same shared audio file — in that case, hand off
        // ownership instead of deleting the file from under the other host.
        var preservedOtherHostDBIDs = Set<UInt64>()
        for idx in manifest.tracks.indices {
            let entry = manifest.tracks[idx]
            if desiredDBIDs.contains(entry.dbid) { continue }
            if entry.owner == store.hostID {
                manifest.tracks[idx].references.removeAll { $0.hasPrefix(store.hostID + ":") }
                if let nextOwnerRef = manifest.tracks[idx].references.first,
                   let sep = nextOwnerRef.firstIndex(of: ":") {
                    manifest.tracks[idx].owner = String(nextOwnerRef[..<sep])
                    if let nextSource = UUID(uuidString: String(nextOwnerRef[nextOwnerRef.index(after: sep)...])) {
                        manifest.tracks[idx].sourceID = nextSource
                    }
                    preservedOtherHostDBIDs.insert(entry.dbid)
                } else {
                    // Keep in record.trackDBIDs so SyncEngine marks it as ours and removes it.
                    let key = desiredTrackIDs.contains(entry.sourceID) ? UUID() : entry.sourceID
                    record.trackDBIDs[key] = entry.dbid
                }
            } else {
                preservedOtherHostDBIDs.insert(entry.dbid)
            }
        }

        if preSyncManifest != originalManifest {
            try folder.requireAvailableStorage()
            try folder.write(preSyncManifest, to: "manifest.json")
        }

        let resolvedWriteArtwork = writeArtwork ?? (store.data.read(PortableSettings.self, from: "settings.json")?.syncArtwork ?? true)
        var options = SyncOptions()
        options.additiveOnly = false
        options.removeUnknownTracks = removeUnknownTracks
        options.preservedOtherHostDBIDs = preservedOtherHostDBIDs
        options.syncPodcasts = syncPodcasts
        options.syncPhotos = syncPhotos
        options.writeArtwork = resolvedWriteArtwork
        options.useAlbumArtistForGrouping = albumArtistGrouping

        let syncPlaylists = playlists.filter { !$0.isFolder && (syncAllMusic || selectedPlaylistIDs.contains($0.id.uuidString)) }
        let request = SyncRequest(
            device: device,
            record: record,
            tracks: desiredPrimary,
            playlists: syncPlaylists,
            shows: shows,
            artworkDir: store.artwork,
            transcodeDir: store.transcodes,
            photoCacheDir: store.hostFolder.url.appendingPathComponent("PhotoCache"),
            photoSelection: photoSelection,
            options: options,
            media: MediaServices(),
            photoLibrary: photoLibrary
        )
        return Prepared(request: request, manifest: manifest, reused: reused, alwaysRuns: true, isMirrorSync: true)
    }

    /// Commits `manifest.json` after `SyncEngine.run()` finishes: drops tracks removed from the iPod
    /// and updates this host's playlist ownership records.
    public static func commitManifest(
        preparedManifest: TransferManifest,
        result: SyncResult,
        device: IPodDevice,
        hostID: String
    ) throws {
        let db = try device.readDatabase()
        let validDBIDs = Set(db.tracks.filter {
            $0.fileURL(mountPoint: device.mountPoint).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        }.map(\.dbid))
        var manifest = preparedManifest
        for idx in manifest.tracks.indices where manifest.tracks[idx].owner == hostID {
            if let actual = result.record.trackDBIDs[manifest.tracks[idx].sourceID] {
                manifest.tracks[idx].dbid = actual
            }
        }
        manifest.tracks.removeAll { !validDBIDs.contains($0.dbid) }

        if !result.record.playlistIDs.isEmpty || manifest.playlists != nil {
            let existingDBPlaylistIDs = Set(db.playlists.map(\.id))
            var playlists = (manifest.playlists ?? []).filter { $0.owner != hostID && existingDBPlaylistIDs.contains($0.id) }
            for (sourceID, devicePlaylistID) in result.record.playlistIDs where existingDBPlaylistIDs.contains(devicePlaylistID) {
                playlists.append(TransferManifest.PlaylistEntry(id: devicePlaylistID, owner: hostID, sourceID: sourceID))
            }
            manifest.playlists = playlists.isEmpty ? nil : playlists
        }

        try DeviceDataFolder(mountPoint: device.mountPoint).write(manifest, to: "manifest.json")
    }

    private struct TrackHashes: Sendable {
        var file: String
        var audio: String
    }

    private static func computeFingerprints(for tracks: [LibraryTrack]) async throws -> [UUID: TrackHashes] {
        var hashes: [UUID: TrackHashes] = [:]
        try await withThrowingTaskGroup(of: (UUID, TrackHashes).self) { group in
            var iterator = tracks.makeIterator()
            func next() {
                guard let track = iterator.next() else { return }
                group.addTask {
                    let url = URL(fileURLWithPath: track.path)
                    let fileFP: String
                    if let cached = track.fileFingerprint, !cached.isEmpty {
                        fileFP = cached
                    } else {
                        fileFP = try FileFingerprint.read(url)
                    }
                    let audioFP: String
                    if let cached = track.audioFingerprint, !cached.isEmpty {
                        audioFP = cached
                    } else {
                        audioFP = (try? AudioFingerprint.read(url)) ?? fileFP
                    }
                    return (track.id, TrackHashes(file: fileFP, audio: audioFP))
                }
            }
            for _ in 0..<max(1, ProcessInfo.processInfo.activeProcessorCount / 2) { next() }
            for try await (id, hash) in group { hashes[id] = hash; next() }
        }
        return hashes
    }
}
