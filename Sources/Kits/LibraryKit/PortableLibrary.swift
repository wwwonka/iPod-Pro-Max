import Foundation

public enum SourceKind: String, Codable, Sendable {
    case music, audiobooks, videos, photos, games
    /// Folders dedicated to one kind of video (Settings → General → Videos).
    case movies, tvShows, musicVideos, webVideos
}

public struct KnownSource: Codable, Equatable, Sendable {
    public var id: UUID
    public var kind: SourceKind
    public var path: String
    public init(id: UUID = UUID(), kind: SourceKind = .music, path: String) {
        self.id = id; self.kind = kind; self.path = path
    }
}

public struct KnownHost: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var sources: [KnownSource]
    public var pluginFolders: [String: [String: String]]?
    public var unpackedPlugins: [String]?
    public var downloadFolder: String?
    public var autoAddedDownloadFolders: [String]?
    /// The main window's frame on this computer (x, y, width, height in screen points): screens differ per host.
    public var windowFrame: [Double]?
    /// Whether this host automatically keeps music folders organized (ADR 0013, off by default).
    public var keepMusicFoldersOrganized: Bool?

    public var isMusicFolderOrganized: Bool { keepMusicFoldersOrganized ?? false }
    public init(
        id: String,
        name: String,
        sources: [KnownSource] = [],
        pluginFolders: [String: [String: String]]? = nil,
        unpackedPlugins: [String]? = nil,
        downloadFolder: String? = nil,
        autoAddedDownloadFolders: [String]? = nil
    ) {
        self.id = id
        self.name = name
        self.sources = sources
        self.pluginFolders = pluginFolders
        self.unpackedPlugins = unpackedPlugins
        self.downloadFolder = downloadFolder
        self.autoAddedDownloadFolders = autoAddedDownloadFolders
    }
    private enum CodingKeys: String, CodingKey {
        case id, name, sources, pluginFolders, unpackedPlugins, downloadFolder, autoAddedDownloadFolders, windowFrame, keepMusicFoldersOrganized
    }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        name = try values.decodeIfPresent(String.self, forKey: .name) ?? id
        sources = try values.decodeIfPresent([KnownSource].self, forKey: .sources) ?? []
        pluginFolders = try values.decodeIfPresent([String: [String: String]].self, forKey: .pluginFolders)
        unpackedPlugins = try values.decodeIfPresent([String].self, forKey: .unpackedPlugins)
        downloadFolder = try values.decodeIfPresent(String.self, forKey: .downloadFolder)
        autoAddedDownloadFolders = try values.decodeIfPresent([String].self, forKey: .autoAddedDownloadFolders)
        windowFrame = try values.decodeIfPresent([Double].self, forKey: .windowFrame)
        keepMusicFoldersOrganized = try values.decodeIfPresent(Bool.self, forKey: .keepMusicFoldersOrganized)
    }
}

public struct KnownHosts: Codable, Sendable {
    public var version = 1
    public var hosts: [KnownHost] = []
    public init() {}
    private enum CodingKeys: String, CodingKey { case version, hosts }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decodeIfPresent(Int.self, forKey: .version) ?? 1
        hosts = try values.decodeIfPresent([KnownHost].self, forKey: .hosts) ?? []
    }
}

/// Minimal identity for a favorite whose source is temporarily unavailable.
public struct PortableFavoriteReference: Codable, Equatable, Sendable {
    public var id: UUID
    public var path: String
    public init(id: UUID, path: String) { self.id = id; self.path = path }
}

public struct PortableLibraryCache: Codable, Equatable, Sendable {
    public var version = 1
    public var tracks: [LibraryTrack]
    public var playlists: [LibraryPlaylist]
    public var videoPlaylists: [LibraryPlaylist]
    public var sourcePaths: [String: String]?
    /// Unresolved historical roots per registered Music source; dropped once all tracks resolve.
    public var sourcePathHistory: [String: [String]]?
    /// Kept separately so unavailable favorites can regain their identity on a later scan.
    public var favoriteReferences: [PortableFavoriteReference]?
    /// Unavailable media is never displayed; retain identity and user metadata until its source returns.
    public var offlineTracks: [LibraryTrack]?
    public init(tracks: [LibraryTrack] = [], playlists: [LibraryPlaylist] = [], videoPlaylists: [LibraryPlaylist] = []) {
        self.tracks = tracks; self.playlists = playlists; self.videoPlaylists = videoPlaylists
    }
    private enum CodingKeys: String, CodingKey { case version, tracks, playlists, videoPlaylists, sourcePaths, sourcePathHistory, favoriteReferences, offlineTracks }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decodeIfPresent(Int.self, forKey: .version) ?? 1
        tracks = try values.decodeIfPresent([LibraryTrack].self, forKey: .tracks) ?? []
        playlists = try values.decodeIfPresent([LibraryPlaylist].self, forKey: .playlists) ?? []
        videoPlaylists = try values.decodeIfPresent([LibraryPlaylist].self, forKey: .videoPlaylists) ?? []
        sourcePaths = try values.decodeIfPresent([String: String].self, forKey: .sourcePaths)
        sourcePathHistory = try values.decodeIfPresent([String: [String]].self, forKey: .sourcePathHistory)
        favoriteReferences = try values.decodeIfPresent([PortableFavoriteReference].self, forKey: .favoriteReferences)
        offlineTracks = try values.decodeIfPresent([LibraryTrack].self, forKey: .offlineTracks)
    }

    /// Merge visible choices without discarding favorites whose media is unavailable,
    /// preserving the order in which favorites were added.
    public mutating func reconcileFavoriteReferences() {
        var pathsByID: [UUID: String] = [:]
        pathsByID.reserveCapacity(tracks.count)
        var allTrackIDs: Set<UUID> = []
        allTrackIDs.reserveCapacity(tracks.count)
        for track in tracks {
            allTrackIDs.insert(track.id)
            if track.isFavorite == true { pathsByID[track.id] = track.path }
        }
        var ordered: [PortableFavoriteReference] = []
        var seen: Set<UUID> = []
        for existing in favoriteReferences ?? [] {
            guard seen.insert(existing.id).inserted else { continue }
            if let path = pathsByID[existing.id] {
                ordered.append(PortableFavoriteReference(id: existing.id, path: path))
            } else if !allTrackIDs.contains(existing.id) {
                ordered.append(existing)
            }
        }
        for track in tracks where track.isFavorite == true && !seen.contains(track.id) {
            seen.insert(track.id)
            ordered.append(PortableFavoriteReference(id: track.id, path: track.path))
        }
        favoriteReferences = ordered
    }

    /// Keep offline references in step when a remembered source changes location.
    public mutating func relocateFavoriteReferences(from previousRoot: String, to newRoot: String, keeping remainingRoots: [String] = [], relocatingCoveredPaths: Set<String> = []) {
        let old = URL(fileURLWithPath: previousRoot).standardizedFileURL.path
        let new = URL(fileURLWithPath: newRoot).standardizedFileURL.path
        guard old != new else { return }
        let oldPrefix = old.hasSuffix("/") ? old : old + "/"
        let retained = remainingRoots.map { root -> String in
            let path = URL(fileURLWithPath: root).standardizedFileURL.path
            return path.hasSuffix("/") ? path : path + "/"
        }
        func relocated(_ value: String) -> String? {
            let path = URL(fileURLWithPath: value).standardizedFileURL.path
            guard path.hasPrefix(oldPrefix),
                  !retained.contains(where: { path.hasPrefix($0) }) || relocatingCoveredPaths.contains(path) else { return nil }
            return new + "/" + path.dropFirst(oldPrefix.count)
        }
        for index in (favoriteReferences ?? []).indices {
            if let path = relocated(favoriteReferences![index].path) { favoriteReferences![index].path = path }
        }
        for index in (offlineTracks ?? []).indices {
            if let path = relocated(offlineTracks![index].path) { offlineTracks![index].path = path }
        }
    }

    /// Explicit removal of a source forgets its unavailable favorite references too.
    public mutating func forgetFavoriteReferences(under root: String, keeping remainingRoots: [String] = []) {
        func prefix(_ path: String) -> String {
            let normalized = URL(fileURLWithPath: path).standardizedFileURL.path
            return normalized.hasSuffix("/") ? normalized : normalized + "/"
        }
        let removed = prefix(root)
        let retained = remainingRoots.map(prefix)
        func shouldForget(_ path: String) -> Bool {
            let path = URL(fileURLWithPath: path).standardizedFileURL.path
            return path.hasPrefix(removed) && !retained.contains { path.hasPrefix($0) }
        }
        favoriteReferences?.removeAll { shouldForget($0.path) }
        offlineTracks?.removeAll { shouldForget($0.path) }
    }

    /// Collapse already-imported overlapping Music sources while preserving playlist references.
    /// The caller supplies a canonical key computed from source-root aliases, not per-track I/O.
    public mutating func coalesceMusicTracks(pathKey: (String) -> String) {
        let playlistIDs = Set(playlists.flatMap(\.trackIDs))
        var groups: [String: [Int]] = [:]
        for index in tracks.indices where tracks[index].mediaKind == .song {
            groups[pathKey(tracks[index].path), default: []].append(index)
        }
        var removed = Set<Int>()
        var remap: [UUID: UUID] = [:]
        for indices in groups.values where indices.count > 1 {
            let preferred = indices.first(where: { playlistIDs.contains(tracks[$0].id) }) ?? indices[0]
            let keep = indices[0]
            var merged = tracks[keep]
            let preferredTrack = tracks[preferred]
            merged.id = preferredTrack.id
            merged.isFavorite = indices.contains(where: { tracks[$0].isFavorite == true }) ? true : preferredTrack.isFavorite
            merged.rating = preferredTrack.rating != 0 ? preferredTrack.rating : indices.map { tracks[$0].rating }.first(where: { $0 != 0 }) ?? 0
            merged.playCount = indices.map { tracks[$0].playCount }.max() ?? 0
            merged.dateAdded = indices.map { tracks[$0].dateAdded }.min() ?? merged.dateAdded
            for index in indices {
                if tracks[index].id != merged.id { remap[tracks[index].id] = merged.id }
                if index != keep { removed.insert(index) }
            }
            tracks[keep] = merged
        }
        guard !removed.isEmpty else { return }
        tracks = tracks.enumerated().compactMap { removed.contains($0.offset) ? nil : $0.element }
        for index in playlists.indices {
            playlists[index].trackIDs = playlists[index].trackIDs.map { remap[$0] ?? $0 }
        }
        for index in (favoriteReferences ?? []).indices {
            if let replacement = remap[favoriteReferences![index].id] { favoriteReferences![index].id = replacement }
        }
    }

    /// Move previously visible but unavailable tracks out of the UI while retaining IDs and choices.
    public mutating func reconcileOfflineTracks(previous: [LibraryTrack], keeping roots: [String]) {
        let prefixes = roots.map { root -> String in
            let path = URL(fileURLWithPath: root).standardizedFileURL.path
            return path.hasSuffix("/") ? path : path + "/"
        }
        let visible = Set(tracks.map(\.id))
        var saved: [UUID: LibraryTrack] = [:]
        for track in (offlineTracks ?? []) + previous where !visible.contains(track.id) && track.mediaKind == .song {
            let path = URL(fileURLWithPath: track.path).standardizedFileURL.path
            if prefixes.contains(where: { path.hasPrefix($0) }) { saved[track.id] = track }
        }
        offlineTracks = saved.values.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    /// Synthetic cache entries are used only as scan identity hints, never as visible media.
    public func cachedTracksIncludingFavorites() -> [LibraryTrack] {
        let visibleIDs = Set(tracks.map(\.id))
        let offline = (offlineTracks ?? []).filter { !visibleIDs.contains($0.id) }
        let known = visibleIDs.union(offline.map(\.id))
        let missing = (favoriteReferences ?? []).filter { !known.contains($0.id) }.map { reference in
            LibraryTrack(id: reference.id, path: reference.path, title: "", fileSize: -1,
                         fileExtension: URL(fileURLWithPath: reference.path).pathExtension, isFavorite: true)
        }
        return tracks + offline + missing
    }
}

/// The saved sort of a cover grid other than Albums.
public struct GridSortSetting: Codable, Equatable, Sendable {
    public var primary: String
    public var secondary: String
    public var ascending: Bool
    public init(primary: String, secondary: String, ascending: Bool) {
        self.primary = primary
        self.secondary = secondary
        self.ascending = ascending
    }
}

public struct PortableSettings: Codable, Equatable, Sendable {
    public var version = 1
    public var syncArtwork = true
    public var musicViewMode = "All Songs"
    /// The sidebar's width in points, and the page last shown in it.
    public var sidebarWidth: Double?
    public var lastTab: String?
    public var sectionTabs: [String: String] = [:]
    public var sidebarOpen = true
    /// Cover width of each grid page (`GridSection.key`: "albums", "games"…), zoomed separately.
    public var gridArtworkSizes: [String: Double] = [:]
    public var playerLCDMode = "title"
    public var playerShowsRemaining = true
    public var temporaryCacheLimitMB = 200
    public var clearSpectrumOnExit = false
    public var clearWaveformsOnExit = false
    /// The icon favorites are drawn with: "heart" or "star".
    public var favoriteIcon = "heart"
    /// Identifiers of the list columns the user hid, shared by every list view; nil keeps the defaults.
    public var hiddenTrackColumns: [String]?
    /// Relative text widths by list kind and stable column ID.
    public var trackColumnWidthsByList: [String: [String: Double]] = [:]
    /// Per-list-kind column overrides (`TrackListKind.rawValue` -> hidden column IDs).
    public var hiddenTrackColumnsByList: [String: [String]] = [:]
    /// Optional columns the user added, per list kind: a list that doesn't name one hides it.
    public var shownTrackColumnsByList: [String: [String]] = [:]
    /// Per-list-kind column order (`TrackListKind.rawValue` -> column IDs); a missing kind keeps the default.
    public var trackColumnOrderByList: [String: [String]] = [:]
    /// Custom row order per sidebar section title, keyed by `SidebarItem.persistentName`.
    public var sidebarOrder: [String: [String]] = [:]
    /// Library entries the user hid with Edit Sidebar (`SidebarEntries`); nil keeps the defaults.
    public var hiddenSidebarEntries: [String]?
    /// App preferences only. Never part of song tags or device sync.
    public var favoriteArtists: Set<String> = []
    /// Browse and Podcasts share the legacy Artists width.
    public var listWidths: [String: Double] = [:]
    /// Albums grid filter, sort keys and direction.
    public var albumFavoritesOnly = false
    public var albumSortPrimary = "title"
    public var albumSortSecondary = "artist"
    public var albumSortAscending = true
    /// Sort of the other cover grids, by their `gridArtworkSizes` key.
    public var gridSorts: [String: GridSortSetting] = [:]
    /// Plug-in quality policy (`Settings → Plug-ins → Downloads`).
    public var preferredFormats: [String]?
    public var minimumBitrateKbps: Int?
    public var acceptYouTubeFallback: Bool?
    public var simultaneousDownloads: Int?
    public init() {}
    private enum CodingKeys: String, CodingKey {
        case version, syncArtwork, musicViewMode, sidebarWidth, lastTab, sectionTabs, sidebarOpen, gridArtworkSizes, favoriteIcon, hiddenTrackColumns, hiddenTrackColumnsByList, shownTrackColumnsByList, trackColumnWidthsByList, trackColumnOrderByList, sidebarOrder, hiddenSidebarEntries, listWidths, favoriteArtists
        case albumFavoritesOnly, albumSortPrimary, albumSortSecondary, albumSortAscending, gridSorts
        case temporaryCacheLimitMB, clearSpectrumOnExit, clearWaveformsOnExit, playerLCDMode, playerShowsRemaining
        case preferredFormats, minimumBitrateKbps, acceptYouTubeFallback, simultaneousDownloads
    }
    private enum LegacyKeys: String, CodingKey { case albumArtworkSize, gameArtworkSize }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        temporaryCacheLimitMB = try values.decodeIfPresent(Int.self, forKey: .temporaryCacheLimitMB) ?? 200
        clearSpectrumOnExit = try values.decodeIfPresent(Bool.self, forKey: .clearSpectrumOnExit) ?? false
        clearWaveformsOnExit = try values.decodeIfPresent(Bool.self, forKey: .clearWaveformsOnExit) ?? false
        playerLCDMode = try values.decodeIfPresent(String.self, forKey: .playerLCDMode) ?? "title"
        playerShowsRemaining = try values.decodeIfPresent(Bool.self, forKey: .playerShowsRemaining) ?? true
        version = try values.decodeIfPresent(Int.self, forKey: .version) ?? 1
        syncArtwork = try values.decodeIfPresent(Bool.self, forKey: .syncArtwork) ?? true
        musicViewMode = try values.decodeIfPresent(String.self, forKey: .musicViewMode) ?? "All Songs"
        sidebarWidth = try values.decodeIfPresent(Double.self, forKey: .sidebarWidth)
        lastTab = try values.decodeIfPresent(String.self, forKey: .lastTab)
        sectionTabs = try values.decodeIfPresent([String: String].self, forKey: .sectionTabs) ?? [:]
        sidebarOpen = try values.decodeIfPresent(Bool.self, forKey: .sidebarOpen) ?? true
        gridArtworkSizes = try values.decodeIfPresent([String: Double].self, forKey: .gridArtworkSizes) ?? [:]
        // Sizes saved one key per page before they were grouped.
        let legacy = try decoder.container(keyedBy: LegacyKeys.self)
        for (key, section) in [(LegacyKeys.albumArtworkSize, "albums"), (.gameArtworkSize, "games")] where gridArtworkSizes[section] == nil {
            if let size = try legacy.decodeIfPresent(Double.self, forKey: key) { gridArtworkSizes[section] = size }
        }
        favoriteIcon = try values.decodeIfPresent(String.self, forKey: .favoriteIcon) ?? "heart"
        hiddenTrackColumns = try values.decodeIfPresent([String].self, forKey: .hiddenTrackColumns)
        trackColumnWidthsByList = try values.decodeIfPresent([String: [String: Double]].self, forKey: .trackColumnWidthsByList) ?? [:]
        hiddenTrackColumnsByList = try values.decodeIfPresent([String: [String]].self, forKey: .hiddenTrackColumnsByList) ?? [:]
        shownTrackColumnsByList = try values.decodeIfPresent([String: [String]].self, forKey: .shownTrackColumnsByList) ?? [:]
        trackColumnOrderByList = try values.decodeIfPresent([String: [String]].self, forKey: .trackColumnOrderByList) ?? [:]
        sidebarOrder = try values.decodeIfPresent([String: [String]].self, forKey: .sidebarOrder) ?? [:]
        hiddenSidebarEntries = try values.decodeIfPresent([String].self, forKey: .hiddenSidebarEntries)
        favoriteArtists = try values.decodeIfPresent(Set<String>.self, forKey: .favoriteArtists) ?? []
        listWidths = try values.decodeIfPresent([String: Double].self, forKey: .listWidths) ?? [:]
        albumFavoritesOnly = try values.decodeIfPresent(Bool.self, forKey: .albumFavoritesOnly) ?? false
        albumSortPrimary = try values.decodeIfPresent(String.self, forKey: .albumSortPrimary) ?? "title"
        albumSortSecondary = try values.decodeIfPresent(String.self, forKey: .albumSortSecondary) ?? "artist"
        albumSortAscending = try values.decodeIfPresent(Bool.self, forKey: .albumSortAscending) ?? true
        gridSorts = try values.decodeIfPresent([String: GridSortSetting].self, forKey: .gridSorts) ?? [:]
        preferredFormats = try values.decodeIfPresent([String].self, forKey: .preferredFormats)
        minimumBitrateKbps = try values.decodeIfPresent(Int.self, forKey: .minimumBitrateKbps)
        acceptYouTubeFallback = try values.decodeIfPresent(Bool.self, forKey: .acceptYouTubeFallback)
        simultaneousDownloads = try values.decodeIfPresent(Int.self, forKey: .simultaneousDownloads)
    }
}

/// All library, artwork and conversion data belongs to the launching iPod.
public struct PortableLibraryStore: Sendable {
    public let data: DeviceDataFolder
    public let hostID: String
    public var hostFolder: DeviceDataFolder {
        DeviceDataFolder(url: data.url.appendingPathComponent("Hosts/\(hostID)", isDirectory: true))
    }
    public var artwork: URL { hostFolder.url.appendingPathComponent("Artwork", isDirectory: true) }
    public var transcodes: URL { hostFolder.url.appendingPathComponent("Transcodes", isDirectory: true) }
    public init(root: URL, hostID: String) {
        data = DeviceDataFolder(mountPoint: root); self.hostID = hostID
    }
    /// This computer's saved window frame, if any.
    public func windowFrame() -> [Double]? {
        data.read(KnownHosts.self, from: "known_hosts.json")?.hosts.first { $0.id == hostID }?.windowFrame
    }

    /// Saves this computer's window frame; nothing is written when it hasn't changed.
    public func saveWindowFrame(_ frame: [Double]) throws {
        guard frame.count == 4, var registry = try data.readChecked(KnownHosts.self, from: "known_hosts.json"), registry.version == 1,
              let index = registry.hosts.firstIndex(where: { $0.id == hostID }),
              registry.hosts[index].windowFrame != frame else { return }
        try data.requireAvailableStorage()
        registry.hosts[index].windowFrame = frame
        try data.write(registry, to: "known_hosts.json")
    }

    public func register(name: String, musicFolder: URL? = nil, audiobooksFolder: URL? = nil) throws -> KnownHost {
        try data.requireAvailableStorage()
        var registry = try data.readChecked(KnownHosts.self, from: "known_hosts.json") ?? KnownHosts()
        guard registry.version == 1 else { throw LibraryStorageError.unsupported("Unsupported known_hosts.json version") }
        var host = registry.hosts.first { $0.id == hostID } ?? KnownHost(id: hostID, name: name)
        host.name = name
        if let musicFolder {
            if let i = host.sources.firstIndex(where: { $0.kind == .music }) { host.sources[i].path = musicFolder.path }
            else { host.sources.append(KnownSource(path: musicFolder.path)) }
        }
        if let audiobooksFolder {
            if let i = host.sources.firstIndex(where: { $0.kind == .audiobooks }) { host.sources[i].path = audiobooksFolder.path }
            else { host.sources.append(KnownSource(kind: .audiobooks, path: audiobooksFolder.path)) }
        }
        registry.hosts.removeAll { $0.id == hostID }; registry.hosts.append(host)
        let previous = data.read(KnownHosts.self, from: "known_hosts.json")
        if previous?.hosts != registry.hosts { try data.write(registry, to: "known_hosts.json") }
        return host
    }
    public func cache() throws -> PortableLibraryCache { try cacheChecked() }
    public func cacheChecked() throws -> PortableLibraryCache {
        try data.requireAvailableStorage()
        let cache = try hostFolder.readChecked(PortableLibraryCache.self, from: "library.json") ?? PortableLibraryCache()
        guard cache.version == 1 else { throw LibraryStorageError.unsupported("Unsupported library.json version") }
        return cache
    }
    public func save(_ cache: PortableLibraryCache) throws { try data.requireAvailableStorage(); try hostFolder.write(cache, to: "library.json") }

    public func currentHost() -> KnownHost? {
        data.read(KnownHosts.self, from: "known_hosts.json")?.hosts.first { $0.id == hostID }
    }

    public func updateCurrentHost(_ mutate: (inout KnownHost) -> Void) throws {
        try data.requireAvailableStorage()
        var registry = try data.readChecked(KnownHosts.self, from: "known_hosts.json") ?? KnownHosts()
        guard registry.version == 1 else { throw LibraryStorageError.unsupported("Unsupported known_hosts.json version") }
        var host = registry.hosts.first { $0.id == hostID } ?? KnownHost(id: hostID, name: hostID)
        mutate(&host)
        registry.hosts.removeAll { $0.id == hostID }
        registry.hosts.append(host)
        try data.write(registry, to: "known_hosts.json")
    }
}

extension PortableLibraryCache {
    /// Songs kept out of the general library: a playlist holds them as unlisted, and no playlist
    /// holds them otherwise. Only songs a plug-in brought; the user's own files are always listed.
    public var unlistedTrackIDs: Set<UUID> {
        var unlisted = Set<UUID>()
        for playlist in playlists {
            guard let out = playlist.unlistedTrackIDs else { continue }
            unlisted.formUnion(Set(out).intersection(playlist.trackIDs))
        }
        guard !unlisted.isEmpty else { return [] }
        for playlist in playlists {
            let out = Set(playlist.unlistedTrackIDs ?? [])
            for id in playlist.trackIDs where !out.contains(id) { unlisted.remove(id) }
        }
        guard !unlisted.isEmpty else { return [] }
        return Set(tracks.lazy.filter { unlisted.contains($0.id) && $0.sourcePluginID?.isEmpty == false }.map(\.id))
    }
}
