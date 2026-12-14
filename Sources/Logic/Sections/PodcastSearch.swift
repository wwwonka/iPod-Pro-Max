import Foundation
import MediaKit

public struct PodcastSearchResult: Identifiable, Decodable {
    public var id: Int { collectionId }
    let collectionId: Int
    let collectionName: String?
    let artistName: String?
    let feedUrl: String?

    public var name: String { collectionName ?? "Untitled" }
    public var artist: String { artistName ?? "" }
    public var feedURL: URL? { feedUrl.flatMap { URL(string: $0) } }
}

/// The Apple Podcasts directory, which needs no account.
public enum PodcastSearch {
    private struct Response: Decodable { let results: [PodcastSearchResult] }

    public static func search(_ term: String) async throws -> [PodcastSearchResult] {
        var comps = URLComponents(string: "https://itunes.apple.com/search")!
        comps.queryItems = [URLQueryItem(name: "media", value: "podcast"), URLQueryItem(name: "limit", value: "25"), URLQueryItem(name: "term", value: term)]
        let data = try await PodcastHTTP.data(PodcastHTTP.request(comps.url!))
        return try JSONDecoder().decode(Response.self, from: data).results.filter { $0.feedURL != nil }
    }
}
