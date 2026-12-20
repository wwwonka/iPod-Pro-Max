import Foundation
import LibraryKit
import MediaKit
import SubscriptionKit

/// The playlists followed on a service, as saved and as shown: their songs, what each one is doing,
/// and the last error. Every change goes through here, so it is saved in order and announced.
@MainActor
public final class SubscribedPlaylists {
    public let didChange = ChangeSignal()
    /// Only how far the downloads are. It comes often, so `didChange` doesn't follow it.
    public let downloadsDidChange = ChangeSignal()
    /// Why downloads don't go where the user expects.
    public private(set) var downloadNotice: String?
    /// Grows with every change, so a list knows when its songs' states are stale.
    public private(set) var revision = 0

    private(set) var all: [SubscriptionEntry] = []
    private(set) var store: PortableLibraryStore?
    private var states: [UUID: [String: SubscribedTrackState]] = [:]
    private var activities: [UUID: Int] = [:]
    /// Nothing happens to this playlist any more.
    var onIdle: (UUID) -> Void = { _ in }
    private var downloads: [UUID: (active: Int, total: Int)] = [:]
    /// Songs just downloaded, shown until the library lists them.
    private var readySongs: [UUID: LibraryTrack] = [:]
    private var checkedCovers: Set<String> = []
    /// The library's songs by id, and the rows already worked out with them.
    private var indexed: (songs: [TrackRow], byID: [String: TrackRow]) = ([], [:])
    private var rowsShown: [UUID: [TrackRow]] = [:]
    /// Titles and covers just changed here: a service can still answer with the old ones for a moment.
    var recentEdits = RemoteMetadataOverrides()
    private var saving: Task<Void, Never>?
    private let preferences: UserDefaults
    private weak var session: LibrarySession?
    private var fileChecks: [UUID: Task<Void, Never>] = [:]
    private var complete: [UUID: Bool] = [:]

    init(preferences: UserDefaults, session: LibrarySession? = nil) {
        self.session = session
        self.preferences = preferences
        remembered = preferences.dictionary(forKey: Self.rememberedKey) as? [String: String] ?? [:]
    }

    // MARK: Reading

    /// By the playlist's id; a subscription's own id works too.
    public subscript(playlistID: String) -> SubscriptionEntry? {
        guard let id = UUID(uuidString: playlistID) else { return nil }
        return all.first { $0.playlistID == id || $0.id == id }
    }

    subscript(id: UUID) -> SubscriptionEntry? { all.first { $0.id == id } }

    public func isSyncing(_ playlistID: String) -> Bool {
        self[playlistID].map { activities[$0.id] != nil } ?? false
    }

    /// How far its downloads are. Nil when nothing is downloading.
    public func downloads(of playlistID: String) -> (active: Int, total: Int)? {
        self[playlistID].flatMap { downloads[$0.id] }
    }

    /// What each of its songs is doing, by the song's key.
    public func songStates(of playlistID: String) -> [String: SubscribedTrackState] {
        guard let entry = self[playlistID] else { return [:] }
        return states[entry.id] ?? SubscribedTrackEntry.liveStates(for: entry.tracks)
    }

    /// What the download button of one of its songs shows. Nil for a song that is here.
    public func download(of row: TrackRow, in playlistID: String) -> DownloadPhase? {
        guard row.path == nil, let key = row.subscriptionKey, let id = self[playlistID]?.id else { return nil }
        return states[id]?[key].flatMap(DownloadPhase.init) ?? .offered
    }

    /// What the download button of these playlists shows, taken together. Local collections have no subscription status.
    public func download(of playlistIDs: [String]) -> DownloadPhase? {
        let entries = playlistIDs.compactMap { self[$0] }
        guard !entries.isEmpty else { return nil }
        if let library = session?.library { indexSongs(in: library) }
        let counts = entries.compactMap { downloads[$0.id] }
        let songs = entries.lazy.flatMap { entry in
            let live = self.states[entry.id] ?? SubscribedTrackEntry.liveStates(for: entry.tracks)
            return entry.tracks.lazy.map { track -> SubscribedTrackState in
                let state = live[track.key] ?? .notDownloaded
                if case .available = state, self.localPath(for: track) == nil { return .notDownloaded }
                return state
            }
        }
        let phase = DownloadPhase(songs: songs, finished: counts.reduce(0) { $0 + $1.active },
                                  total: counts.reduce(0) { $0 + $1.total })
        guard phase == .downloaded else { return phase }
        // A folder can be opened without ever building the rows of its children.
        var checking = false
        for entry in entries where !entry.tracks.isEmpty {
            if complete[entry.id] == false { return .offered }
            if complete[entry.id] == nil {
                checking = true
                checkFiles(of: entry)
            }
        }
        return checking ? nil : .downloaded
    }

    private func localPath(for track: SubscribedTrackEntry) -> String? {
        guard let id = track.libraryTrackID else { return nil }
        return indexed.byID[id.uuidString]?.path ?? readySongs[id]?.path
    }

    /// Verify only a candidate for the checkmark, once per revision, off the UI thread.
    private func checkFiles(of entry: SubscriptionEntry) {
        let id = entry.id
        guard fileChecks[id] == nil else { return }
        let paths = Array(Set(entry.tracks.compactMap(localPath(for:))))
        fileChecks[id] = Task(priority: .utility) { [weak self] in
            let present = await Self.filesPresent(paths)
            guard let self, !Task.isCancelled else { return }
            self.fileChecks[id] = nil
            self.complete[id] = present
            self.downloadsDidChange.send()
        }
    }

    private nonisolated static func filesPresent(_ paths: [String]) async -> Bool {
        let cores = max(1, ProcessInfo.processInfo.activeProcessorCount)
        let size = max(32, (paths.count + cores - 1) / cores)
        return await withTaskGroup(of: Bool.self) { group in
            for start in stride(from: 0, to: paths.count, by: size) {
                let batch = paths[start..<min(paths.count, start + size)]
                group.addTask {
                    batch.allSatisfy { !Task.isCancelled && FileManager.default.fileExists(atPath: $0) }
                }
            }
            for await present in group where !present { group.cancelAll(); return false }
            return true
        }
    }

    private func invalidateFiles() {
        for task in fileChecks.values { task.cancel() }
        fileChecks.removeAll()
        complete.removeAll()
    }

    public func coverURL(of playlistID: String) -> URL? {
        guard let key = self[playlistID]?.artworkKey, !key.isEmpty, let store else { return nil }
        let url = store.artwork.appendingPathComponent("\(key).jpg")
        if checkedCovers.contains(key) { return url }
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        checkedCovers.insert(key)
        return url
    }

    /// What is being synced, in words, and the playlist it is about.
    public var activity: (text: String, playlistID: String)? {
        guard let entry = activities.keys.first.flatMap({ self[$0] }) else { return nil }
        if let count = downloads[entry.id], count.total > 0 {
            return ("Downloading \(min(count.active + 1, count.total)) of \(count.total) in “\(entry.title)”…", entry.playlistID.uuidString)
        }
        return ("Syncing “\(entry.title)”…", entry.playlistID.uuidString)
    }

    /// What the sidebar shows of a subscribed playlist.
    public func sidebarInfo(for playlist: PlaylistInfo) -> SidebarSubscription {
        let entry = self[playlist.id] ?? playlist.subscriptionID.flatMap { self[$0] }
        return SidebarSubscription(sourcePluginID: entry?.sourcePluginID ?? remembered[playlist.id.uppercased()],
                                   isSyncing: isSyncing(playlist.id), error: entry?.lastError)
    }

    private func indexSongs(in library: Library) {
        guard !indexed.songs.sameStorage(as: library.songRows) else { return }
        indexed = (library.songRows, Dictionary(library.songRows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }))
        // Once published, a song must no longer mask a later removal from the library.
        readySongs = readySongs.filter { indexed.byID[$0.key.uuidString] == nil }
        rowsShown = [:]
        invalidateFiles()
    }

    /// A playlist's rows: the service's order, with the songs not downloaded yet. The same array
    /// comes back until the playlist or the library changes.
    public func rows(for playlist: PlaylistInfo, library: Library) -> [TrackRow] {
        guard let entry = self[playlist.id] else { return library.rowsByPlaylist[playlist.id] ?? [] }
        indexSongs(in: library)
        if let rows = rowsShown[entry.id] { return rows }
        let rows = entry.tracks.enumerated().map { index, item in
            var row = item.libraryTrackID.flatMap { indexed.byID[$0.uuidString] ?? readySongs[$0].map(TrackRow.init(downloaded:)) }
                ?? TrackRow(awaited: item)
            row.subscriptionKey = item.key
            row.number = "\(index + 1)"
            return row
        }
        rowsShown[entry.id] = rows
        return rows
    }

    /// The playlists and folders inside a folder (or at the top), in the sidebar's order, each with
    /// its cover and songs, for a grid.
    func grid(of folder: String?, in library: Library) -> [AlbumInfo] {
        library.playlists.filter { $0.parentID == folder }.map { playlist in
            let songs = playlist.isFolder
                ? library.playlists.filter { $0.parentID == playlist.id }.flatMap { rows(for: $0, library: library) }
                : rows(for: playlist, library: library)
            let entry = self[playlist.id]
            return AlbumInfo(id: Self.gridID(of: playlist.id), title: playlist.name, year: "", genre: nil,
                             artworkKey: coverKey(of: playlist, songs: songs, artwork: library.artworkFolder), rows: songs, durationMs: 0,
                             artist: playlist.isFolder ? "Playlist Folder" : (entry?.owner ?? ""),
                             sourcePluginID: entry?.sourcePluginID, notes: entry?.description,
                             placeholderSymbol: PlaylistArtwork.symbol(isFolder: playlist.isFolder))
        }
    }

    /// The playlist a cell of the grid stands for.
    nonisolated static func playlistID(inGrid id: String) -> String {
        id.hasPrefix(gridPrefix) ? String(id.dropFirst(gridPrefix.count)) : id
    }
    /// The grid's cell of a playlist.
    public nonisolated static func gridID(of playlist: String) -> String { gridPrefix + playlist }
    private nonisolated static let gridPrefix = "playlist:"

    /// A folder has its own artwork only. Song artwork always follows the original playlist order.
    private func fallbackKey(of playlist: PlaylistInfo, songs: [TrackRow]) -> String? {
        playlist.isFolder ? nil : songs.first { $0.artworkKey != nil }?.artworkKey
    }

    func pageCover(of playlist: PlaylistInfo, in library: Library) -> URL? {
        let artwork = library.artworkFolder
        if let own = coverURL(of: playlist.id) ?? PlaylistCovers.shared.url(for: playlist.id, artworkFolder: artwork) {
            return own
        }
        guard !playlist.isFolder, let key = fallbackKey(of: playlist, songs: rows(for: playlist, library: library))
        else { return nil }
        return artwork?.appendingPathComponent(key + ".jpg")
    }

    /// The grid finds covers by a key under the artwork folder: the playlist's own, else its first song's.
    private func coverKey(of playlist: PlaylistInfo, songs: [TrackRow], artwork: URL?) -> String? {
        let own = coverURL(of: playlist.id) ?? PlaylistCovers.shared.url(for: playlist.id, artworkFolder: artwork)
        if let own = own?.standardizedFileURL, let base = artwork?.standardizedFileURL.path, own.path.hasPrefix(base + "/") {
            return String(own.deletingPathExtension().path.dropFirst(base.count + 1))
        }
        return fallbackKey(of: playlist, songs: songs)
    }

    // MARK: Changing

    /// What an edit does to the state of each song.
    enum SongStates {
        case keep
        /// Worked out again from what is saved of each song.
        case reset
        case live([String: SubscribedTrackState])
    }

    /// Reads the saved subscriptions. False when both copies were damaged and the list starts over.
    func open(_ store: PortableLibraryStore) async -> Bool {
        self.store = store
        let saved = await Task.detached(priority: .utility) {
            let result = SubscriptionsStore.load(from: store.data)
            SubscriptionsStore.cleanupOrphanedPartFiles(in: DownloadFolder(for: store).url)
            return result
        }.value
        all = saved.document.subscriptions
        for entry in all { states[entry.id] = SubscribedTrackEntry.liveStates(for: entry.tracks) }
        announce()
        return !saved.bothCorrupted
    }

    func add(_ entry: SubscriptionEntry) {
        all.append(entry)
        states[entry.id] = SubscribedTrackEntry.liveStates(for: entry.tracks)
        save()
        announce()
    }

    func remove(_ id: UUID) {
        all.removeAll { $0.id == id }
        states[id] = nil
        activities[id] = nil
        downloads[id] = nil
        save()
        announce()
    }

    /// `saved: false` for progress, which the next checkpoint writes.
    @discardableResult
    func update(_ id: UUID, songs: SongStates = .keep, saved: Bool = true, _ change: (inout SubscriptionEntry) -> Void) -> SubscriptionEntry? {
        guard let index = all.firstIndex(where: { $0.id == id }) else { return nil }
        change(&all[index])
        switch songs {
        case .keep: break
        case .reset: states[id] = SubscribedTrackEntry.liveStates(for: all[index].tracks)
        case .live(let live): states[id] = live
        }
        if saved { save() }
        announce()
        return all[index]
    }

    /// Keeps what a sync found, except a title or cover changed here moments ago. Returns what is kept.
    func finishSync(of id: UUID, with result: SubscriptionSyncResult) -> SubscriptionEntry {
        var entry = result.updatedEntry
        // Changed by the user while this sync ran.
        entry.excludesUnofficialTracks = self[id]?.excludesUnofficialTracks
        recentEdits.applyActive(to: &entry)
        update(id, songs: .live(result.liveStates)) { $0 = entry }
        return entry
    }

    public func dismissError(of playlistID: String) {
        if let entry = self[playlistID] { update(entry.id) { $0.lastError = nil } }
    }

    /// How far a sync is. Everything that shows the playlist hears of it only when more than the
    /// downloads' progress changed.
    func show(_ progress: SubscriptionSyncProgress) {
        let id = progress.subscriptionID
        guard let entry = self[id] else { return }
        downloads[id] = (progress.downloadStats.active, progress.downloadStats.totalToDownload)
        var next = entry
        next.tracks = progress.entries
        next.lastError = progress.errorBanner
        if let url = progress.artworkURL { next.artworkURL = url }
        if let key = progress.artworkKey { next.artworkKey = key }
        guard next != entry else {
            states[id] = progress.liveStates
            downloadsDidChange.send()
            return
        }
        update(id, songs: .live(progress.liveStates), saved: false) { $0 = next }
    }

    /// Shown at once, before the sync answers.
    func setState(_ state: SubscribedTrackState, of key: String, in id: UUID) {
        states[id]?[key] = state
        downloadsDidChange.send()
    }

    func setDownloads(_ count: (active: Int, total: Int)?, of id: UUID) { downloads[id] = count }

    func setDownloadNotice(_ text: String) { downloadNotice = text }

    /// Several things can happen to a playlist at once; it is busy until all of them end.
    func beginActivity(_ id: UUID) {
        activities[id, default: 0] += 1
        announce()
    }

    func endActivity(_ id: UUID) {
        let left = (activities[id] ?? 1) - 1
        activities[id] = left > 0 ? left : nil
        announce()
        if left <= 0 { onIdle(id) }
    }

    func endAllActivity(_ id: UUID) {
        activities[id] = nil
        downloads[id] = nil
        announce()
        onIdle(id)
    }

    func addReadySongs(_ songs: [LibraryTrack], replacing replaced: some Sequence<UUID> = []) {
        invalidateFiles()
        for song in songs { readySongs[song.id] = song }
        for id in replaced { readySongs[id] = nil }
        rowsShown = [:]
        revision += 1
    }

    /// This cover's file is known to exist, or no longer does.
    func setCover(_ key: String, exists: Bool) {
        let changed = exists ? checkedCovers.insert(key).inserted : checkedCovers.remove(key) != nil
        if changed { revision += 1 }
    }

    func announce() {
        invalidateFiles()
        rememberServices()
        rowsShown = [:]
        revision += 1
        didChange.send()
        downloadsDidChange.send()
    }

    // MARK: Saving

    private func save() {
        guard let store else { return }
        let document = SubscriptionsDocument(version: 1, subscriptions: all), previous = saving
        saving = Task.detached(priority: .utility) {
            await previous?.value
            try? SubscriptionsStore.save(document, to: store.data)
        }
    }

    /// Writes the list as it is now, after everything waiting, and removes unfinished downloads.
    func finish() async {
        activities = [:]
        save()
        await saving?.value
        guard let store else { return }
        await Task.detached(priority: .utility) {
            SubscriptionsStore.cleanupOrphanedPartFiles(in: DownloadFolder(for: store).url)
        }.value
    }

    // MARK: Services remembered

    private static let rememberedKey = "SubscriptionPluginByPlaylist"
    /// Each playlist's service from the last run, so the sidebar shows its icon before the
    /// subscriptions are read.
    private var remembered: [String: String]

    private func rememberServices() {
        guard !all.isEmpty else { return }
        let current = Dictionary(all.map { ($0.playlistID.uuidString.uppercased(), $0.sourcePluginID) }, uniquingKeysWith: { first, _ in first })
        guard current != remembered else { return }
        remembered = current
        preferences.set(current, forKey: Self.rememberedKey)
    }
}

private extension TrackRow {
    /// A song just downloaded, before the library lists it.
    init(downloaded song: LibraryTrack) {
        self.init(id: song.id.uuidString, title: song.title, artist: song.artist ?? "", album: song.album ?? "", number: "",
                  year: song.year > 0 ? "\(song.year)" : "", duration: formatDuration(song.durationMs), path: song.path,
                  hasLyrics: song.hasLyrics, artworkKey: song.artworkKey, dateAdded: song.dateAdded, isFavorite: song.isFavorite == true,
                  albumArtist: song.albumArtist ?? "", genre: song.genre ?? "", composer: song.composer ?? "",
                  discNumber: song.discNumber, rating: song.rating,
                  comment: song.comment ?? "", grouping: song.grouping ?? "",
                  bpm: song.bpm, bitrate: song.bitrate, fileSize: song.fileSize,
                  fileExtension: song.fileExtension, isLossless: song.isLossless,
                  dateModified: song.dateModified)
    }

    /// A song of the service that isn't on this computer.
    init(awaited item: SubscribedTrackEntry) {
        let song = item.trackRef, length = song.durationMs ?? 0
        let year = song.releaseDate.map { String($0.prefix(4)) }.flatMap { Int($0) == nil ? nil : $0 }
        self.init(id: item.key, title: song.title, artist: song.artists.joined(separator: ", "), album: song.album ?? "", number: "",
                  year: year ?? "", duration: length > 0 ? formatDuration(length) : "", path: nil)
    }
}
