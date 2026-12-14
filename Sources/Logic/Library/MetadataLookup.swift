import Foundation
import LibraryKit
import MetadataKit
import PluginKit

/// Finds the information, covers and lyrics of songs online, for the metadata editor.
public struct MetadataLookup: Sendable {
    public struct Found: Sendable {
        public var match: MetadataMatch
        public var cover: Data?
    }

    static let nothingFound = "No metadata matches found."

    /// The online services, replaced in tests.
    var search: @Sendable (MetadataQuery, _ everywhere: Bool) async -> [MetadataMatch] = {
        await MetadataFinderService.shared.search(query: $0, forceAllProviders: $1)
    }
    var download: @Sendable (_ oneOf: [URL]) async -> Data? = {
        await MetadataFinderService.shared.fetchFirstWorkingArtwork(from: $0)?.data
    }
    var findLyrics: @Sendable (LyricsQuery) async -> LyricsResolver.Resolution = {
        await LyricsResolver(providers: LyricsResolver.defaultChain()).resolve(query: $0, rejectNonCJKForCJKQuery: false)
    }

    public init() {}

    /// The best match first. `everywhere` asks every service instead of stopping at the first good answer.
    public func matches(for song: LibraryTrack, everywhere: Bool) async -> [MetadataMatch] {
        await search(MetadataQuery(title: song.title, artist: song.artist, album: song.album,
                                   durationMs: song.durationMs, filePath: song.path), everywhere)
    }

    /// The cover of this match, or of another one of the same album or song.
    public func cover(for match: MetadataMatch, among matches: [MetadataMatch]) async -> Data? {
        let places = Self.covers(of: match, among: matches)
        return places.isEmpty ? nil : await download(places)
    }

    /// Any cover the services know for this song.
    public func cover(for song: LibraryTrack) async -> Data? {
        await download(await matches(for: song, everywhere: true).compactMap(\.artworkURL))
    }

    /// Each song's best match. A cover they share is downloaded once.
    public func find(_ songs: [LibraryTrack]) async -> [UUID: Found] {
        let answers = await Self.each(songs) { ($0.id, await matches(for: $0, everywhere: false)) }
        var found: [UUID: Found] = [:]
        var covers: [URL: (places: [URL], songs: [UUID])] = [:]
        for (id, matches) in answers {
            guard let best = matches.first else { continue }
            found[id] = Found(match: best)
            let places = Self.covers(of: best, among: matches)
            if let first = places.first { covers[first, default: (places, [])].songs.append(id) }
        }
        for (songs, cover) in await Self.each(Array(covers.values), { ($0.songs, await download($0.places)) }) {
            for id in songs { found[id]?.cover = cover }
        }
        return found
    }

    public func lyrics(for songs: [LibraryTrack]) async -> [UUID: LyricsResolver.Resolution] {
        let answers = await Self.each(songs) { song in
            (song.id, await findLyrics(LyricsQuery(title: song.title, artist: song.artist, album: song.album,
                                                   durationSeconds: song.durationMs > 0 ? song.durationMs / 1000 : nil)))
        }
        return Dictionary(answers) { first, _ in first }
    }

    private static func covers(of match: MetadataMatch, among matches: [MetadataMatch]) -> [URL] {
        var places = [match.artworkURL].compactMap { $0 }
        for other in matches where other.album?.caseInsensitiveCompare(match.album ?? "") == .orderedSame
            || other.title.caseInsensitiveCompare(match.title) == .orderedSame {
            if let place = other.artworkURL, !places.contains(place) { places.append(place) }
        }
        return places
    }

    /// One item per core at a time; stops taking new ones once cancelled.
    private static func each<Item: Sendable, Answer: Sendable>(
        _ items: [Item], _ work: @escaping @Sendable (Item) async -> Answer
    ) async -> [Answer] {
        await withTaskGroup(of: Answer.self) { group in
            var waiting = items.makeIterator()
            for _ in 0..<ProcessInfo.processInfo.activeProcessorCount {
                if let item = waiting.next() { group.addTask(priority: .utility) { await work(item) } }
            }
            var answers: [Answer] = []
            for await answer in group {
                answers.append(answer)
                if !Task.isCancelled, let item = waiting.next() { group.addTask(priority: .utility) { await work(item) } }
            }
            return answers
        }
    }
}
