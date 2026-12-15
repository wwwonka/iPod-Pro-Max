import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import PluginKit

public final class MetadataFinderService: Sendable {
    public static let shared = MetadataFinderService()

    private let providers: [any MetadataLookupProvider]
    private let session: URLSession
    private let prioritizeFirstProvider: Bool

    init(
        providers: [any MetadataLookupProvider]? = nil,
        session: URLSession = .shared
    ) {
        if let providers {
            self.providers = providers
            self.prioritizeFirstProvider = false
        } else {
            self.providers = [
                ITunesLookupProvider(session: session),
                AcoustIDProvider(session: session),
                MusicBrainzProvider(session: session),
            ]
            self.prioritizeFirstProvider = true
        }
        self.session = session
    }

    public func search(query: MetadataQuery, forceAllProviders: Bool = false) async -> [MetadataMatch] {
        if !forceAllProviders, prioritizeFirstProvider, let primary = providers.first {
            let primaryMatches = (try? await primary.search(query: query)) ?? []
            if let best = primaryMatches.max(by: { $0.score < $1.score }),
               best.score >= 0.88,
               best.artworkURL != nil {
                return MetadataScoring.ranked(primaryMatches)
            }
            let fallbacks = Array(providers.dropFirst())
            let extraMatches: [MetadataMatch] = await withTaskGroup(of: [MetadataMatch].self) { group in
                for provider in fallbacks {
                    group.addTask {
                        (try? await provider.search(query: query)) ?? []
                    }
                }
                var out: [MetadataMatch] = []
                for await m in group { out.append(contentsOf: m) }
                return out
            }
            return MetadataScoring.ranked(primaryMatches + extraMatches)
        }

        return await withTaskGroup(of: [MetadataMatch].self) { group in
            for provider in providers {
                group.addTask {
                    (try? await provider.search(query: query)) ?? []
                }
            }
            var combined: [MetadataMatch] = []
            for await matches in group {
                combined.append(contentsOf: matches)
            }
            return MetadataScoring.ranked(combined)
        }
    }

    func fetchArtworkData(from url: URL) async -> Data? {
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("iPodProMax/1.0 (https://github.com/wwwonka/iPod-Pro-Max)", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await session.portableData(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              !data.isEmpty else {
            return nil
        }
        return data
    }

    /// Tries candidate artwork URLs in order until one downloads valid image data (skipping Cover Art Archive 404s).
    public func fetchFirstWorkingArtwork(from urls: [URL], maxAttempts: Int = 5) async -> (url: URL, data: Data)? {
        var seen = Set<URL>()
        let unique = urls.filter { seen.insert($0).inserted }.prefix(maxAttempts)
        for url in unique {
            if Task.isCancelled { return nil }
            if let data = await fetchArtworkData(from: url) {
                return (url, data)
            }
        }
        return nil
    }
}
