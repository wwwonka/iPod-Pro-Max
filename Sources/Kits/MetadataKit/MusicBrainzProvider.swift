import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import PluginKit

struct MusicBrainzProvider: MetadataLookupProvider {
    let name = "MusicBrainz"
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func search(query: MetadataQuery) async throws -> [MetadataMatch] {
        var terms: [String] = []
        let cleanTitle = query.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanTitle.isEmpty {
            terms.append("recording:\"\(escapeLucene(cleanTitle))\"")
        }
        if let artist = query.artist?.trimmingCharacters(in: .whitespacesAndNewlines), !artist.isEmpty {
            terms.append("artist:\"\(escapeLucene(artist))\"")
        }
        if let album = query.album?.trimmingCharacters(in: .whitespacesAndNewlines), !album.isEmpty {
            terms.append("release:\"\(escapeLucene(album))\"")
        }
        guard !terms.isEmpty else { return [] }

        var components = URLComponents(string: "https://musicbrainz.org/ws/2/recording")!
        components.queryItems = [
            URLQueryItem(name: "query", value: terms.joined(separator: " AND ")),
            URLQueryItem(name: "fmt", value: "json"),
            URLQueryItem(name: "limit", value: "8"),
        ]
        guard let url = components.url else { return [] }

        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("iPodProMax/1.0 (https://github.com/wwwonka/iPod-Pro-Max)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await session.portableData(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            return []
        }

        let decoded = try JSONDecoder().decode(MBSearchResponse.self, from: data)
        return parseRecordings(decoded.recordings, query: query, source: name)
    }

    func lookupRecording(id: String) async throws -> [MetadataMatch] {
        var components = URLComponents(string: "https://musicbrainz.org/ws/2/recording/\(id)")!
        components.queryItems = [
            URLQueryItem(name: "inc", value: "artists+releases+media+tags"),
            URLQueryItem(name: "fmt", value: "json"),
        ]
        guard let url = components.url else { return [] }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("iPodProMax/1.0 (https://github.com/wwwonka/iPod-Pro-Max)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await session.portableData(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            return []
        }
        let rec = try JSONDecoder().decode(MBRecording.self, from: data)
        return parseRecordings([rec], query: MetadataQuery(title: rec.title), source: "AcoustID")
    }

    private func parseRecordings(_ recordings: [MBRecording], query: MetadataQuery, source: String) -> [MetadataMatch] {
        let wantedAlbum = query.album?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return recordings.compactMap { rec in
            let artistName = rec.artistCredit?.compactMap { ($0.name ?? $0.artist?.name ?? "") + ($0.joinphrase ?? "") }.joined()
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let release = rec.releases?.first(where: { rel in
                if let wantedAlbum, !wantedAlbum.isEmpty, rel.title.lowercased() == wantedAlbum {
                    return true
                }
                return false
            }) ?? rec.releases?.first(where: { $0.status == "Official" }) ?? rec.releases?.first
            let releaseID = release?.id
            let year = release?.date.flatMap { Int($0.prefix(4)) }
            let media = release?.media?.first
            let trackNumber = media?.track?.first?.number.flatMap { Int($0) }
            let trackCount = media?.trackCount
            let discNumber = media?.position
            let discCount = release?.media?.count
            let genre = rec.tags?.sorted(by: { ($0.count ?? 0) > ($1.count ?? 0) }).first?.name.capitalized
            let artworkURL = releaseID.flatMap { URL(string: "https://coverartarchive.org/release/\($0)/front-500") }

            return MetadataMatch(
                id: "\(source):\(rec.id)",
                source: source,
                score: MetadataScoring.musicBrainz(providerScore: rec.score, title: rec.title, query: query),
                title: rec.title,
                artist: artistName?.isEmpty == false ? artistName : nil,
                album: release?.title,
                albumArtist: nil,
                year: year,
                trackNumber: trackNumber,
                trackCount: trackCount,
                discNumber: discNumber,
                discCount: discCount,
                genre: genre,
                musicBrainzReleaseID: releaseID,
                artworkURL: artworkURL
            )
        }
    }

    private func escapeLucene(_ text: String) -> String {
        let specials = CharacterSet(charactersIn: "+-&|!(){}[]^\"~*?:\\/")
        var out = ""
        for scalar in text.unicodeScalars {
            if specials.contains(scalar) { out.append("\\") }
            out.unicodeScalars.append(scalar)
        }
        return out
    }
}

private struct MBSearchResponse: Decodable {
    let recordings: [MBRecording]
}

private struct MBRecording: Decodable {
    let id: String
    let score: Int?
    let title: String
    let artistCredit: [MBArtistCredit]?
    let releases: [MBRelease]?
    let tags: [MBTag]?

    enum CodingKeys: String, CodingKey {
        case id, score, title, releases, tags
        case artistCredit = "artist-credit"
    }
}

private struct MBArtistCredit: Decodable {
    let name: String?
    let joinphrase: String?
    let artist: MBArtist?
}

private struct MBArtist: Decodable {
    let name: String?
}

private struct MBRelease: Decodable {
    let id: String
    let title: String
    let status: String?
    let date: String?
    let media: [MBMedia]?
}

private struct MBMedia: Decodable {
    let position: Int?
    let trackCount: Int?
    let track: [MBTrack]?

    enum CodingKeys: String, CodingKey {
        case position, track
        case trackCount = "track-count"
    }
}

private struct MBTrack: Decodable {
    let number: String?
}

private struct MBTag: Decodable {
    let count: Int?
    let name: String
}
