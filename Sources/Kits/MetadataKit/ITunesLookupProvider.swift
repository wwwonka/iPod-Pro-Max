import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import PluginKit

struct ITunesLookupProvider: MetadataLookupProvider {
    let name = "iTunes"
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func search(query: MetadataQuery) async throws -> [MetadataMatch] {
        let artistTitle = [query.artist, query.title]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        var matches: [MetadataMatch] = []
        if !artistTitle.isEmpty {
            matches = try await searchEntity(term: artistTitle, entity: "song", query: query)
        }
        if matches.isEmpty, let album = query.album?.trimmingCharacters(in: .whitespacesAndNewlines), !album.isEmpty {
            let albumTerm = [query.artist, album]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            matches = try await searchEntity(term: albumTerm, entity: "album", query: query)
        }
        return matches
    }

    private func searchEntity(term: String, entity: String, query: MetadataQuery) async throws -> [MetadataMatch] {
        var components = URLComponents(string: "https://itunes.apple.com/search")!
        components.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "entity", value: entity),
            URLQueryItem(name: "limit", value: "10"),
        ]
        guard let url = components.url else { return [] }

        let (data, response) = try await session.portableData(for: URLRequest(url: url, timeoutInterval: 10))
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            return []
        }

        let decoded = try JSONDecoder().decode(ITunesSearchResponse.self, from: data)
        let scoring = MetadataScoring.ITunesQuery(query: query, isAlbumSearch: entity == "album")
        return decoded.results.compactMap { item in
            let title = item.trackName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let albumTitle = item.collectionName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let effectiveTitle = !title.isEmpty ? title : albumTitle
            guard !effectiveTitle.isEmpty else { return nil }

            let year = item.releaseDate.flatMap { Int($0.prefix(4)) }
            let highResArtwork = item.artworkUrl100?
                .replacingOccurrences(of: "100x100bb", with: "600x600bb")

            return MetadataMatch(
                id: "iTunes:\(item.trackId ?? item.collectionId ?? Int.random(in: 1...999_999))",
                source: name,
                score: scoring.score(
                    title: effectiveTitle,
                    artist: item.artistName,
                    album: albumTitle,
                    durationMs: item.trackTimeMillis
                ),
                title: effectiveTitle,
                artist: item.artistName,
                album: item.collectionName,
                albumArtist: item.collectionArtistName ?? item.artistName,
                year: year,
                trackNumber: item.trackNumber,
                trackCount: item.trackCount,
                discNumber: item.discNumber,
                discCount: item.discCount,
                genre: item.primaryGenreName,
                musicBrainzReleaseID: nil,
                artworkURL: highResArtwork.flatMap(URL.init(string:))
            )
        }
    }

}

private struct ITunesSearchResponse: Decodable {
    let results: [ITunesTrack]
}

private struct ITunesTrack: Decodable {
    let trackId: Int?
    let collectionId: Int?
    let trackName: String?
    let artistName: String?
    let collectionName: String?
    let collectionArtistName: String?
    let primaryGenreName: String?
    let releaseDate: String?
    let trackNumber: Int?
    let trackCount: Int?
    let discNumber: Int?
    let discCount: Int?
    let trackTimeMillis: Int?
    let artworkUrl100: String?
}
