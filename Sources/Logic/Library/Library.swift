import Foundation
import LibraryKit

/// `library.json`, as far as the lists need it.
private struct LibraryDocument: Decodable {
    public struct FavoriteReference: Decodable {
        var id: String
    }
    var tracks: [Track]
    var playlists: [PlaylistInfo]?
    var favoriteReferences: [FavoriteReference]?
    /// Ids of the songs kept out of the general library (`PortableLibraryCache.unlistedTrackIDs`).
    var unlisted: Set<String>? = nil
}

/// Everything the views need, computed once off the main thread so a render never regroups.
public struct Library {
    public var source: String
    public var allRows: [TrackRow]
    /// Every song, to find one by its id: `allRows` and those kept out of the library (playlists
    /// and Favorites still show them). The same storage as `allRows` when none is kept out.
    public var songRows: [TrackRow] = []
    var unlistedIDs: Set<String> = []
    public var artists: [NamedGroup]
    public var rowsByArtist: [String: [TrackRow]]
    public var albumsByArtist: [String: [AlbumInfo]]
    /// Where the covers are kept (`<key>.jpg`); nil for a library without any.
    public var artworkFolder: URL?
    public var playlists: [PlaylistInfo]
    public var rowsByPlaylist: [String: [TrackRow]]
    public var videoPlaylists: [PlaylistInfo] = []
    public var videoRows: [TrackRow] = []
    public var videoRowsByCategory: [VideoCategory: [TrackRow]] = [:]
    public var rowsByVideoPlaylist: [String: [TrackRow]] = [:]
    public var trackIDs: Set<String> = []
    /// What a section's `Filter` looks through, by song id: folded once while indexing.
    public var filterIndex: [String: FilterEntry] = [:]
    public var loadMs: Int
    public var indexMs: Int
    public var favoriteRows: [TrackRow] = []
    public var recentRows: [TrackRow] = []
    public var albums: [AlbumInfo] = []
    /// Albums per shelf (Soundtracks, Classical), worked out once while indexing.
    public var shelfAlbums: [AlbumShelf: [AlbumInfo]] = [:]
    /// The Browse view of each shelf: its artists (composers) and their albums on that shelf.
    public var shelfBrowse: [AlbumShelf: BrowseIndex] = [:]
    public var recentAlbums: [AlbumInfo] = []
    /// Decoded music tracks kept for instant in-memory metadata updates.
    public var tracks: [Track] = []

    /// The same library with photos where available and the section symbol otherwise: a new
    /// list, so the pages showing artists reload.
    func withArtistPhotos(_ photo: (String) -> URL?) -> Library {
        var library = self
        library.artists = artists.map { var artist = $0; artist.photo = photo(artist.id); return artist }
        library.shelfBrowse = shelfBrowse.mapValues { $0.withPhotos { photo($0.id) } }
        return library
    }

    /// Updates favorite state across every pre-indexed collection (used in-memory when no portable root is open).
    public mutating func applyFavorite(_ favorite: Bool, ids: Set<String>) {
        func update(_ rows: inout [TrackRow]) {
            for index in rows.indices where ids.contains(rows[index].id) {
                rows[index].isFavorite = favorite
            }
        }
        func updateAlbums(_ list: inout [AlbumInfo]) {
            for index in list.indices {
                update(&list[index].rows)
            }
        }
        update(&songRows)
        update(&allRows)
        update(&recentRows)
        favoriteRows = songRows.filter(\.isFavorite)
        for key in rowsByArtist.keys { if var r = rowsByArtist[key] { update(&r); rowsByArtist[key] = r } }
        for key in rowsByPlaylist.keys { if var r = rowsByPlaylist[key] { update(&r); rowsByPlaylist[key] = r } }
        updateAlbums(&albums)
        updateAlbums(&recentAlbums)
        for key in albumsByArtist.keys { if var a = albumsByArtist[key] { updateAlbums(&a); albumsByArtist[key] = a } }
        for key in shelfAlbums.keys { if var a = shelfAlbums[key] { updateAlbums(&a); shelfAlbums[key] = a } }
        for shelf in shelfBrowse.keys {
            if var b = shelfBrowse[shelf] {
                for key in b.albumsByGroup.keys { if var a = b.albumsByGroup[key] { updateAlbums(&a); b.albumsByGroup[key] = a } }
                for key in b.rowsByGroup.keys { if var r = b.rowsByGroup[key] { update(&r); b.rowsByGroup[key] = r } }
                shelfBrowse[shelf] = b
            }
        }
    }

    /// The Artists page as a Browse view.
    public var artistBrowse: BrowseIndex { BrowseIndex(groups: artists, albumsByGroup: albumsByArtist, rowsByGroup: rowsByArtist) }

    /// The Browse view a page shows, or nil when the page isn't one.
    public func browse(for page: SidebarItem) -> BrowseIndex? {
        if page == .artists { return artistBrowse }
        if let shelf = page.albumShelf { return shelfBrowse[shelf] ?? BrowseIndex(groups: [], albumsByGroup: [:], rowsByGroup: [:]) }
        return nil
    }

    public static func portable(_ cache: PortableLibraryCache, source: String, artworkFolder: URL? = nil) -> Library {
        let tracks = cache.tracks.filter { $0.kind == nil || $0.kind == .song }.map {
            Track(id: $0.id.uuidString, title: $0.title, path: $0.path, artist: $0.artist, album: $0.album,
                  albumArtist: $0.albumArtist, year: $0.year, trackNumber: $0.trackNumber, trackCount: $0.trackCount,
                  discNumber: $0.discNumber, discCount: $0.discCount, durationMs: $0.durationMs, genre: $0.genre, artworkKey: $0.artworkKey, lyrics: $0.lyrics, hasLyrics: $0.hasLyrics, dateAdded: $0.dateAdded, rating: $0.rating, isFavorite: $0.isFavorite, section: $0.section, audioFingerprint: $0.audioFingerprint, isVideoSound: $0.isVideoSound, composer: $0.composer,
                  comment: $0.comment, grouping: $0.grouping, bpm: $0.bpm, bitrate: $0.bitrate,
                  fileSize: $0.fileSize, fileExtension: $0.fileExtension, isLossless: $0.isLossless, dateModified: $0.dateModified, compilation: $0.compilation)
        }
        let playlists = cache.playlists.map {
            PlaylistInfo(
                id: $0.id.uuidString,
                name: $0.name,
                trackIDs: $0.trackIDs.map(\.uuidString),
                isFolder: $0.isFolder,
                parentID: $0.parentID?.uuidString,
                subscriptionID: $0.subscriptionID?.uuidString
            )
        }
        let videoPlaylists = cache.videoPlaylists.map { PlaylistInfo(id: $0.id.uuidString, name: $0.name, trackIDs: $0.trackIDs.map(\.uuidString)) }
        let unlisted = Set(cache.unlistedTrackIDs.map(\.uuidString))
        var library = index(LibraryDocument(tracks: tracks, playlists: playlists, unlisted: unlisted), source: source)
        library.videoPlaylists = videoPlaylists
        let videos = cache.tracks.filter { $0.kind == .video }.map { track in
            TrackRow(id: track.id.uuidString, title: track.title,
                     artist: track.artist ?? "", album: track.album ?? "",
                     number: track.trackNumber > 0 ? "\(track.trackNumber)" : "",
                     year: track.year > 0 ? "\(track.year)" : "",
                     duration: formatDuration(track.durationMs), path: track.path,
                     artworkKey: track.artworkKey, dateAdded: track.dateAdded,
                     albumArtist: track.albumArtist ?? "", genre: track.genre ?? "", composer: track.composer ?? "",
                     discNumber: track.discNumber, rating: track.rating,
                     comment: track.comment ?? "", grouping: track.grouping ?? "",
                     bpm: track.bpm, bitrate: track.bitrate, fileSize: track.fileSize,
                     fileExtension: track.fileExtension, isLossless: track.isLossless,
                     dateModified: track.dateModified)
        }
        library.videoRows = videos
        let categoryByID = Dictionary(uniqueKeysWithValues: cache.tracks.filter { $0.kind == .video }.map {
            ($0.id.uuidString, $0.videoCategory ?? ($0.sourcePluginID != nil ? .webVideo : .movie))
        })
        library.videoRowsByCategory = Dictionary(grouping: videos) { categoryByID[$0.id] ?? .movie }
        let videoByID = Dictionary(uniqueKeysWithValues: videos.map { ($0.id, $0) })
        library.rowsByVideoPlaylist = Dictionary(uniqueKeysWithValues: videoPlaylists.map { playlist in
            let playlistRows = playlist.trackIDs.compactMap { videoByID[$0] }.enumerated().map { idx, row in
                var copy = row
                copy.number = "\(idx + 1)"
                return copy
            }
            return (playlist.id, playlistRows)
        })
        library = library.applyingArtworkFolder(artworkFolder)
        library.trackIDs = Set(library.songRows.map(\.id))
        return library
    }

    public func applyingArtworkFolder(_ artworkFolder: URL?) -> Library {
        var copy = self
        copy.artworkFolder = artworkFolder
        if let artworkFolder {
            copy.artists = copy.artists.map { artist in
                var artist = artist
                if let key = artist.artworkKey {
                    let url = artworkFolder.appendingPathComponent("\(key).jpg")
                    if FileManager.default.fileExists(atPath: url.path) { artist.cover = url }
                }
                return artist
            }
        }
        return copy
    }

    public func updatingMetadata(_ updatedTracks: [LibraryTrack], savedArtworkKey: String?) -> Library {
        let byID = Dictionary(uniqueKeysWithValues: updatedTracks.map { ($0.id.uuidString, $0) })
        let byPath = Dictionary(
            updatedTracks.compactMap { $0.path.isEmpty ? nil : ($0.path, $0) },
            uniquingKeysWith: { _, latest in latest }
        )
        let nextTracks = tracks.map { track -> Track in
            guard let edited = byID[track.id] ?? track.path.flatMap({ byPath[$0] }) else { return track }
            var copy = track
            copy.title = edited.title
            copy.artist = edited.artist
            copy.album = edited.album
            copy.isVideoSound = edited.isVideoSound
            copy.albumArtist = edited.albumArtist
            copy.year = edited.year > 0 ? edited.year : nil
            copy.trackNumber = edited.trackNumber > 0 ? edited.trackNumber : nil
            copy.trackCount = edited.trackCount > 0 ? edited.trackCount : nil
            copy.discNumber = edited.discNumber > 0 ? edited.discNumber : nil
            copy.discCount = edited.discCount > 0 ? edited.discCount : nil
            copy.compilation = edited.compilation
            copy.genre = edited.genre
            copy.composer = edited.composer
            copy.comment = edited.comment
            copy.grouping = edited.grouping
            copy.bpm = edited.bpm
            copy.bitrate = edited.bitrate
            copy.fileSize = edited.fileSize
            copy.fileExtension = edited.fileExtension
            copy.isLossless = edited.isLossless
            copy.dateModified = edited.dateModified
            copy.section = edited.section
            copy.lyrics = edited.lyrics
            copy.hasLyrics = edited.hasLyrics
            copy.isFavorite = edited.isFavorite
            copy.artworkKey = savedArtworkKey ?? edited.artworkKey
            return copy
        }
        let doc = LibraryDocument(
            tracks: nextTracks,
            playlists: playlists,
            favoriteReferences: favoriteRows.map { LibraryDocument.FavoriteReference(id: $0.id) },
            unlisted: unlistedIDs
        )
        var indexed = Self.index(doc, source: source).applyingArtworkFolder(artworkFolder)
        indexed.videoPlaylists = videoPlaylists
        indexed.videoRows = videoRows
        indexed.videoRowsByCategory = videoRowsByCategory
        indexed.rowsByVideoPlaylist = rowsByVideoPlaylist
        return indexed
    }

    /// After an edit that only touched playlists: rebuilds the playlist lists and their rows from the
    /// rows already indexed, without re-sorting the tracks or checking artwork on disk. O(tracks).
    public func reindexingPlaylists(from cache: PortableLibraryCache) -> Library {
        var library = self
        library.playlists = cache.playlists.map {
            PlaylistInfo(id: $0.id.uuidString, name: $0.name, trackIDs: $0.trackIDs.map(\.uuidString),
                     isFolder: $0.isFolder, parentID: $0.parentID?.uuidString, subscriptionID: $0.subscriptionID?.uuidString)
        }
        library.videoPlaylists = cache.videoPlaylists.map { PlaylistInfo(id: $0.id.uuidString, name: $0.name, trackIDs: $0.trackIDs.map(\.uuidString)) }
        func numbered(_ playlists: [PlaylistInfo], _ rows: [TrackRow]) -> [String: [TrackRow]] {
            let byID = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            return Dictionary(playlists.map { playlist in
                (playlist.id, playlist.trackIDs.compactMap { byID[$0] }.enumerated().map { index, row in
                    var copy = row
                    copy.number = "\(index + 1)"
                    return copy
                })
            }, uniquingKeysWith: { first, _ in first })
        }
        library.rowsByPlaylist = numbered(library.playlists, songRows)
        library.rowsByVideoPlaylist = numbered(library.videoPlaylists, videoRows)
        return library
    }

    /// The library named by the arguments or the environment, for previews and checks.
    public static func load(arguments: [String], log: @escaping @Sendable (String) -> Void) async -> Library {
        await Task.detached(priority: .userInitiated) {
            let start = Date()
            let (document, source) = readDocument(arguments: arguments, log: log)
            let loaded = Date()
            var library = index(document, source: source)
            library.loadMs = ms(start, loaded)
            library.indexMs = ms(loaded, Date())
            return library
        }.value
    }

    private static func readDocument(arguments: [String], log: (String) -> Void) -> (LibraryDocument, String) {
        for url in candidateURLs(arguments: arguments) {
            guard let data = try? Data(contentsOf: url) else { continue }
            do {
                let decoder = JSONDecoder()
                let iso = ISO8601DateFormatter()
                let fractionalISO = ISO8601DateFormatter()
                fractionalISO.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                decoder.dateDecodingStrategy = .custom { decoder in
                    let value = try decoder.singleValueContainer()
                    if let number = try? value.decode(Double.self) { return Date(timeIntervalSinceReferenceDate: number) }
                    let string = try value.decode(String.self)
                    if let date = iso.date(from: string) ?? fractionalISO.date(from: string) { return date }
                    throw DecodingError.dataCorruptedError(in: value, debugDescription: "Invalid track date")
                }
                let document = try decoder.decode(LibraryDocument.self, from: data)
                // An empty library would leave nothing to scroll: fall through to the synthetic one.
                if !document.tracks.isEmpty { return (document, url.path) }
            } catch {
                log("Could not decode \(url.path): \(error)")
            }
        }
        return (synthetic(count: 5000), "5 000 pistes synthétiques (aucune bibliothèque trouvée)")
    }

    /// `--library <path>` or `IPPM_LIBRARY` first, then the real app's library on this Mac, then
    /// the Mac's home folder as Parallels shares it with Windows and Linux guests.
    private static func candidateURLs(arguments: [String]) -> [URL] {
        var paths: [String] = []
        if let i = arguments.firstIndex(of: "--library"), i + 1 < arguments.count {
            paths.append(arguments[i + 1])
        }
        if let env = ProcessInfo.processInfo.environment["IPPM_LIBRARY"] {
            paths.append(env)
        }
        let suffix = "Library/Application Support/iPod Pro Max/library.json"
        #if os(macOS)
        paths.append(NSHomeDirectory() + "/" + suffix)
        #elseif os(Windows)
        paths.append(#"\\Mac\Home\"# + suffix.replacingOccurrences(of: "/", with: #"\"#))
        #else
        paths.append("/media/psf/Home/" + suffix)
        #endif
        paths.append("library.json")
        return paths.map { URL(fileURLWithPath: $0) }
    }

    private static func index(_ document: LibraryDocument, source: String) -> Library {
        let tracks = document.tracks
        // Folded once per track: sorted without case or accents, like the artist list.
        func fold(_ s: String?) -> String { (s ?? "").folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        func key(_ t: Track) -> (String, String, Int, Int) {
            (fold(t.albumArtist ?? t.artist), fold(t.album), t.discNumber ?? 0, t.trackNumber ?? 0)
        }
        let sorted = tracks.map { (key($0), $0) }.sorted { $0.0 < $1.0 }.map(\.1)
        let unlisted = document.unlisted ?? []
        var all: [TrackRow] = [], songs: [TrackRow] = []
        all.reserveCapacity(sorted.count)
        var byArtist: [String: [TrackRow]] = [:]
        var tracksByArtist: [String: [Track]] = [:]
        var byID: [String: TrackRow] = [:]
        byID.reserveCapacity(sorted.count)
        var filterIndex: [String: FilterEntry] = [:]
        filterIndex.reserveCapacity(sorted.count)
        for t in sorted {
            let row = makeRow(for: t, year: (t.year ?? 0) > 0 ? "\(t.year!)" : "")
            byID[t.id] = row
            filterIndex[t.id] = FilterEntry(words: FastSearch.filterKey(row, albumArtist: t.albumArtist, genre: t.genre, composer: t.composer),
                                            durationMs: t.durationMs ?? 0, rating: t.rating ?? 0)
            if !unlisted.isEmpty {
                songs.append(row)
                if unlisted.contains(t.id) { continue }
            }
            all.append(row)
            byArtist[t.albumArtist ?? row.artist, default: []].append(row)
            tracksByArtist[t.albumArtist ?? row.artist, default: []].append(t)
        }
        if unlisted.isEmpty { songs = all }
        let playlists = document.playlists ?? []
        var byPlaylist: [String: [TrackRow]] = [:]
        for p in playlists {
            byPlaylist[p.id] = p.trackIDs.compactMap { byID[$0] }.enumerated().map { idx, row in
                var copy = row
                copy.number = "\(idx + 1)"
                return copy
            }
        }
        let albums = tracksByArtist.mapValues(albumInfos)
        func groups(_ d: [String: [TrackRow]]) -> [NamedGroup] {
            d.map { name, rows in
                let list = albums[name] ?? []
                return NamedGroup(id: name, count: rows.count, albumCount: list.count { $0.id != AlbumInfo.videosID }, artworkKey: list.first { $0.artworkKey != nil }?.artworkKey)
            }
            .sorted { $0.id.localizedCaseInsensitiveCompare($1.id) == .orderedAscending }
        }
        var library = Library(source: source, allRows: all,
                       artists: groups(byArtist), rowsByArtist: byArtist,
                       albumsByArtist: albums, artworkFolder: nil,
                       playlists: playlists, rowsByPlaylist: byPlaylist,
                       loadMs: 0, indexMs: 0)
        library.songRows = songs
        library.unlistedIDs = unlisted
        library.filterIndex = filterIndex
        if let refs = document.favoriteReferences, !refs.isEmpty {
            let refIDs = Set(refs.map(\.id))
            library.favoriteRows = refs.compactMap { byID[$0.id] }.filter(\.isFavorite)
                + songs.filter { $0.isFavorite && !refIDs.contains($0.id) }
        } else {
            library.favoriteRows = songs.filter(\.isFavorite)
        }
        // Newest day first; within a day, the library's own order (artist, album, disc, track), so
        // an album imported in one go stays together whatever order its files were read in.
        let calendar = Calendar.current
        let days: [Date] = all.map { row in row.dateAdded.map { calendar.startOfDay(for: $0) } ?? .distantPast }
        let recentOrder: [Int] = all.indices.sorted { a, b in days[a] == days[b] ? a < b : days[a] > days[b] }
        library.recentRows = recentOrder.map { all[$0] }
        library.albums = albums.keys.sorted().flatMap { artist in
            (albums[artist] ?? []).filter { $0.id != AlbumInfo.videosID }.map { album in
                var album = album
                album.artist = artist
                album.id = "\(artist.utf8.count):\(artist)\(album.id)"
                return album
            }
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        library.shelfAlbums = Dictionary(grouping: library.albums.filter { AlbumShelf.of(section: $0.section, genre: $0.genre) != nil }) { AlbumShelf.of(section: $0.section, genre: $0.genre)! }
        library.shelfBrowse = library.shelfAlbums.mapValues { BrowseIndex(albums: $0, artists: library.artists) }
        // Compute recency once during indexing, never while the view renders.
        var datedAlbums: [(index: Int, album: AlbumInfo, latest: Date)] = library.albums.enumerated().map { index, album in
            (index, album, album.rows.compactMap(\.dateAdded).max() ?? Date.distantPast)
        }
        datedAlbums.sort { $0.latest == $1.latest ? $0.index < $1.index : $0.latest > $1.latest }
        library.recentAlbums = datedAlbums.map { $0.album }
        library.trackIDs = Set(library.songRows.map(\.id))
        library.tracks = tracks
        return library
    }

    /// One table row for a decoded track; the lists only read these fields.
    private static func makeRow(for t: Track, year: String) -> TrackRow {
        TrackRow(
            id: t.id, title: t.title,
            artist: t.artist ?? "Unknown Artist",
            album: t.album ?? "",
            number: (t.trackNumber ?? 0) > 0 ? "\(t.trackNumber!)" : "",
            year: year,
            duration: formatDuration(t.durationMs ?? 0), path: t.path, lyrics: t.lyrics,
            hasLyrics: t.hasLyrics ?? false, artworkKey: t.artworkKey, dateAdded: t.dateAdded,
            isFavorite: t.isFavorite ?? false, audioFingerprint: t.audioFingerprint,
            albumArtist: t.albumArtist ?? "", genre: t.genre ?? "", composer: t.composer ?? "",
            discNumber: t.discNumber ?? 0, rating: t.rating ?? 0,
            comment: t.comment ?? "", grouping: t.grouping ?? "",
            bpm: t.bpm ?? 0, bitrate: t.bitrate ?? 0, fileSize: t.fileSize ?? 0,
            fileExtension: t.fileExtension ?? "", isLossless: t.isLossless ?? false,
            dateModified: t.dateModified, trackCount: t.trackCount ?? 0, discCount: t.discCount ?? 0,
            compilation: t.compilation ?? false, lyricsPresent: t.hasLyrics ?? false,
            section: (t.section ?? MusicSection.resolve(explicit: nil, genre: t.genre, compilation: t.compilation ?? false)).title
        )
    }

    /// An artist's albums, newest first like the iPod's own list; the songs arrive in album order.
    private static func albumInfos(_ tracks: [Track]) -> [AlbumInfo] {
        var order: [String] = []
        var byAlbum: [String: [Track]] = [:]
        for t in tracks {
            let name = t.isVideoSound == true ? AlbumInfo.videosID : t.album ?? ""
            if byAlbum[name] == nil { order.append(name) }
            byAlbum[name, default: []].append(t)
        }
        let albums = order.map { name -> AlbumInfo in
            let songs = byAlbum[name] ?? []
            let year = songs.compactMap(\.year).filter { $0 > 0 }.min()
            let rated = songs.compactMap(\.rating).filter { $0 > 0 }
            let rating = rated.isEmpty ? 0 : Int((Double(rated.reduce(0, +)) / Double(rated.count)).rounded())
            return AlbumInfo(
                id: name, title: name == AlbumInfo.videosID ? "Videos" : name.isEmpty ? "Unknown Album" : name, year: year.map(String.init) ?? "",
                genre: songs.compactMap(\.genre).first { !$0.isEmpty },
                section: songs.compactMap(\.section).first,
                artworkKey: songs.compactMap(\.artworkKey).first,
                rows: songs.map { makeRow(for: $0, year: "") },
                durationMs: songs.reduce(0) { $0 + ($1.durationMs ?? 0) },
                rating: rating)
        }
        return albums.sorted { a, b in
            if a.year != b.year { return (Int(a.year) ?? 0) > (Int(b.year) ?? 0) }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
    }

    private static func synthetic(count: Int) -> LibraryDocument {
        let tracks = (0..<count).map { i in
            Track(id: "\(i)", title: "Morceau \(i % 12 + 1)", artist: "Artiste \(i / 120)",
                  album: "Album \(i / 12)", year: 1970 + i % 50, trackNumber: i % 12 + 1,
                  discNumber: 1, durationMs: 180_000 + (i * 7_919) % 240_000)
        }
        let playlists = [
            PlaylistInfo(id: "p1", name: "Favoris", trackIDs: stride(from: 0, to: count, by: 37).map { "\($0)" }),
            PlaylistInfo(id: "p2", name: "Pour courir", trackIDs: stride(from: 5, to: count, by: 53).map { "\($0)" }),
        ]
        return LibraryDocument(tracks: tracks, playlists: playlists)
    }

    public init(source: String, allRows: [TrackRow], artists: [NamedGroup], rowsByArtist: [String: [TrackRow]],
                albumsByArtist: [String: [AlbumInfo]], artworkFolder: URL? = nil, playlists: [PlaylistInfo],
                rowsByPlaylist: [String: [TrackRow]], videoPlaylists: [PlaylistInfo] = [],
                videoRows: [TrackRow] = [], videoRowsByCategory: [VideoCategory: [TrackRow]] = [:],
                rowsByVideoPlaylist: [String: [TrackRow]] = [:], trackIDs: Set<String> = [], loadMs: Int,
                indexMs: Int, favoriteRows: [TrackRow] = [], recentRows: [TrackRow] = [],
                albums: [AlbumInfo] = [], shelfAlbums: [AlbumShelf: [AlbumInfo]] = [:],
                shelfBrowse: [AlbumShelf: BrowseIndex] = [:], recentAlbums: [AlbumInfo] = [],
                tracks: [Track] = []) {
        self.source = source
        self.allRows = allRows
        songRows = allRows
        self.artists = artists
        self.rowsByArtist = rowsByArtist
        self.albumsByArtist = albumsByArtist
        self.artworkFolder = artworkFolder
        self.playlists = playlists
        self.rowsByPlaylist = rowsByPlaylist
        self.videoPlaylists = videoPlaylists
        self.videoRows = videoRows
        self.videoRowsByCategory = videoRowsByCategory
        self.rowsByVideoPlaylist = rowsByVideoPlaylist
        self.trackIDs = trackIDs
        self.loadMs = loadMs
        self.indexMs = indexMs
        self.favoriteRows = favoriteRows
        self.recentRows = recentRows
        self.albums = albums
        self.shelfAlbums = shelfAlbums
        self.shelfBrowse = shelfBrowse
        self.recentAlbums = recentAlbums
        self.tracks = tracks
    }
}
public func ms(_ a: Date, _ b: Date) -> Int { Int(b.timeIntervalSince(a) * 1000) }
