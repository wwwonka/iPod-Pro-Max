import Foundation
import LibraryKit

public enum GlobalSearchResultType: String, Hashable, Sendable {
    case song, artist, album, playlist
    case podcastShow, podcastEpisode
    case audiobook, audiobookChapter
    case video
}

public enum GlobalSearchDestination: Hashable, Sendable {
    case page(SidebarItem)
    case musicTrack(id: String)
    case musicArtist(id: String)
    case musicAlbum(id: String)
    case playlist(id: String)
    case podcastShow(id: String)
    case podcastEpisode(showID: String, episodeID: String)
    case audiobook(id: String)
    case audiobookChapter(bookID: String, chapterID: String)
    case video(id: String)
}

public struct GlobalSearchResult: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var type: GlobalSearchResultType
    public var subtitle: String?
    public var artworkKey: String?
    public var thumbnailURL: URL?
    public var destination: GlobalSearchDestination

    public init(id: String, title: String, type: GlobalSearchResultType, subtitle: String? = nil,
                artworkKey: String? = nil, thumbnailURL: URL? = nil,
                destination: GlobalSearchDestination) {
        self.id = id
        self.title = title
        self.type = type
        self.subtitle = subtitle
        self.artworkKey = artworkKey
        self.thumbnailURL = thumbnailURL
        self.destination = destination
    }
}

struct GlobalSearchEntry: Sendable {
    var result: GlobalSearchResult
    var titleKey: String
    var subtitleKey: String
    var priority: Int
    var order: Int
}

/// A local, flattened projection of the app's already-indexed data. It folds strings once and never
/// scans folders or reaches a network.
public struct GlobalSearchIndex: Sendable {
    public static let defaultLimit = 20
    private var entries: [GlobalSearchEntry]

    public init() { entries = [] }
    init(entries: [GlobalSearchEntry]) { self.entries = entries }

    public static func make(library: Library?, podcasts: [PodcastShow], audiobooks: [AudiobookEntry]) -> GlobalSearchIndex {
        var entries: [GlobalSearchEntry] = []
        var order = 0

        func append(_ result: GlobalSearchResult, subtitle: String?, priority: Int) {
            entries.append(GlobalSearchEntry(
                result: result,
                titleKey: FastSearch.fold(result.title),
                subtitleKey: FastSearch.fold(subtitle ?? ""),
                priority: priority,
                order: order))
            order += 1
        }

        if let library {
            for row in library.songRows {
                let subtitle = [row.artist, row.album].filter { !$0.isEmpty }.joined(separator: " · ")
                append(GlobalSearchResult(
                    id: "song:\(row.id)", title: row.title, type: .song,
                    subtitle: subtitle.isEmpty ? nil : subtitle, artworkKey: row.artworkKey,
                    destination: .musicTrack(id: row.id)), subtitle: subtitle, priority: 0)
            }
            for artist in library.artists where !artist.id.isEmpty {
                let subtitle = artist.albumCount > 0
                    ? "\(artist.albumCount) album\(artist.albumCount == 1 ? "" : "s")"
                    : "\(artist.count) song\(artist.count == 1 ? "" : "s")"
                append(GlobalSearchResult(
                    id: "artist:\(artist.id)", title: artist.displayName ?? artist.id,
                    type: .artist, subtitle: subtitle, artworkKey: artist.artworkKey,
                    destination: .musicArtist(id: artist.id)), subtitle: subtitle, priority: 0)
            }
            for album in library.albums {
                let subtitle = album.artist.isEmpty ? nil : album.artist
                append(GlobalSearchResult(
                    id: "album:\(album.id)", title: album.title, type: .album,
                    subtitle: subtitle, artworkKey: album.artworkKey,
                    destination: .musicAlbum(id: album.id)), subtitle: subtitle, priority: 0)
            }
            for playlist in library.playlists where !playlist.isFolder {
                append(GlobalSearchResult(
                    id: "playlist:\(playlist.id)", title: playlist.name, type: .playlist,
                    subtitle: "\(playlist.trackIDs.count) song\(playlist.trackIDs.count == 1 ? "" : "s")",
                    destination: .playlist(id: playlist.id)),
                    subtitle: "\(playlist.trackIDs.count) songs", priority: 0)
            }
            for row in library.videoRows {
                let subtitle = row.artist.isEmpty ? nil : row.artist
                append(GlobalSearchResult(
                    id: "video:\(row.id)", title: row.title, type: .video,
                    subtitle: subtitle, artworkKey: row.artworkKey,
                    destination: .video(id: row.id)), subtitle: subtitle, priority: 3)
            }
        }

        for show in podcasts {
            let episodeCount = show.episodes.count
            let subtitle = show.author.map { author in
                "\(author) · \(episodeCount) episode\(episodeCount == 1 ? "" : "s")"
            } ?? "\(episodeCount) episode\(episodeCount == 1 ? "" : "s")"
            append(GlobalSearchResult(
                id: "podcast-show:\(show.id.uuidString)", title: show.title, type: .podcastShow,
                subtitle: subtitle, thumbnailURL: show.imageURL,
                destination: .podcastShow(id: show.id.uuidString)), subtitle: subtitle, priority: 1)
            for episode in show.sortedEpisodes {
                let episodeSubtitle = show.title
                append(GlobalSearchResult(
                    id: "podcast-episode:\(episode.id.uuidString)", title: episode.title,
                    type: .podcastEpisode, subtitle: episodeSubtitle,
                    thumbnailURL: show.imageURL,
                    destination: .podcastEpisode(showID: show.id.uuidString, episodeID: episode.id.uuidString)),
                    subtitle: episodeSubtitle, priority: 1)
            }
        }

        for book in audiobooks {
            let subtitle = book.author.isEmpty ? nil : book.author
            append(GlobalSearchResult(
                id: "audiobook:\(book.id)", title: book.title, type: .audiobook,
                subtitle: subtitle, destination: .audiobook(id: book.id)),
                subtitle: subtitle, priority: 2)
            for chapter in book.chapters {
                append(GlobalSearchResult(
                    id: "audiobook-chapter:\(chapter.id)", title: chapter.title,
                    type: .audiobookChapter, subtitle: book.title,
                    artworkKey: chapter.artworkKey,
                    destination: .audiobookChapter(bookID: book.id, chapterID: chapter.id.uuidString)),
                    subtitle: book.title, priority: 2)
            }
        }

        return GlobalSearchIndex(entries: entries)
    }

    public func search(_ query: String, limit: Int = GlobalSearchIndex.defaultLimit) -> [GlobalSearchResult] {
        let needle = FastSearch.fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !needle.isEmpty else { return [] }
        let keptLimit = min(max(limit, 0), 100)
        guard keptLimit > 0 else { return [] }

        var matches: [(score: Int, entry: GlobalSearchEntry)] = []
        matches.reserveCapacity(min(entries.count, keptLimit))
        for entry in entries {
            guard !Task.isCancelled else { break }
            if entry.titleKey.hasPrefix(needle) {
                matches.append((0, entry))
            } else if FastSearch.containsUTF8(entry.titleKey, needle: needle) {
                matches.append((1, entry))
            } else if !entry.subtitleKey.isEmpty,
                      FastSearch.containsUTF8(entry.subtitleKey, needle: needle) {
                matches.append((2, entry))
            }
        }
        matches.sort {
            if $0.entry.priority != $1.entry.priority { return $0.entry.priority < $1.entry.priority }
            if $0.score != $1.score { return $0.score < $1.score }
            return $0.entry.order < $1.entry.order
        }
        return matches.prefix(keptLimit).map(\.entry.result)
    }
}

/// A cancellable search session. Every new query cancels the previous one; stale completions return
/// no results, and there is no network or media-file work on a keystroke.
@MainActor
public final class GlobalSearchController {
    private var index = GlobalSearchIndex()
    private var task: Task<[GlobalSearchResult], Never>?
    private var generation = 0
    private var libraryRevision = -1
    private var podcastRevision = -1
    private var audiobookSignature = ""

    public init() {}

    public func update(library: Library?, podcasts: [PodcastShow], audiobooks: [AudiobookEntry],
                       libraryRevision: Int? = nil, podcastRevision: Int? = nil) {
        var changed = false
        if let libraryRevision {
            if self.libraryRevision != libraryRevision {
                self.libraryRevision = libraryRevision
                changed = true
            }
        } else {
            changed = true
        }
        if let podcastRevision {
            if self.podcastRevision != podcastRevision {
                self.podcastRevision = podcastRevision
                changed = true
            }
        } else {
            changed = true
        }
        let nextSignature = audiobooks.isEmpty ? "" : audiobooks.map { "\($0.id):\($0.title):\($0.author):\($0.chapters.count)" }.joined(separator: "|")
        if nextSignature != audiobookSignature {
            audiobookSignature = nextSignature
            changed = true
        }
        guard changed else { return }
        replace(library: library, podcasts: podcasts, audiobooks: audiobooks)
    }

    public func replace(library: Library?, podcasts: [PodcastShow], audiobooks: [AudiobookEntry]) {
        cancel()
        index = GlobalSearchIndex.make(library: library, podcasts: podcasts, audiobooks: audiobooks)
    }

    public func cancel() {
        generation &+= 1
        task?.cancel()
        task = nil
    }

    public func search(_ query: String, limit: Int = GlobalSearchIndex.defaultLimit) async -> [GlobalSearchResult] {
        cancel()
        generation &+= 1
        let current = generation
        let snapshot = index
        let task: Task<[GlobalSearchResult], Never> = Task.detached(priority: .userInitiated) {
            guard !Task.isCancelled else { return [] }
            let results = snapshot.search(query, limit: limit)
            guard !Task.isCancelled else { return [] }
            return results
        }
        self.task = task
        let results = await task.value
        guard current == generation, !task.isCancelled else { return [] }
        return results
    }
}
