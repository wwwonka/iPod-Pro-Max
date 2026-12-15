import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import PluginKit

/// Searches Spotify via Pathfinder `searchDesktop` with `/v1/search` fallback and scores candidates.
struct SpotifyTrackSearch: Sendable {
    let client: SpotifyClient
    let tokenManager: TokenManager
    let hashes: PathfinderHashes

    /// Propagates `.unauthorized` immediately and surfaces `.rateLimited` if all search backends rate-limit.
    func searchBestTrack(
        input: PlaylistAddTrackInput,
        accessToken: String,
        clientToken: String?,
        config: Pathfinder.Config,
        preResolvedSearchHash: String? = nil
    ) async throws -> TrackRef? {
        var queries: [String] = []
        if let isrc = input.isrc?.trimmingCharacters(in: .whitespacesAndNewlines), !isrc.isEmpty {
            queries.append("isrc:\(isrc)")
        }
        let cleanTitle = input.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanArtist = input.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanTitle.isEmpty && !cleanArtist.isEmpty {
            queries.append("\(cleanTitle) \(cleanArtist)")
        } else if !cleanTitle.isEmpty {
            queries.append(cleanTitle)
        }

        var lastRateLimitError: PluginError?

        // 1. Prefer Pathfinder `searchDesktop` (Web Player endpoint; avoids /v1/search 429 quotas).
        var hash: String
        if let preResolvedSearchHash {
            hash = preResolvedSearchHash
        } else {
            hash = await hashes.resolve(
                operationName: "searchDesktop",
                defaultHash: config.searchDesktopHash,
                allowBundleDiscovery: true
            ) ?? config.searchDesktopHash
        }
        var didRefreshHash = false

        if !hash.isEmpty, let pfURL = URL(string: Pathfinder.mutationEndpointV2) {
            for query in queries {
                guard let body = Pathfinder.buildSearchDesktopBody(query: query, limit: 10, sha256Hash: hash) else { continue }
                let req = SpotifyClient.authorizedRequest(
                    url: pfURL,
                    token: accessToken,
                    clientToken: clientToken,
                    userAgent: config.userAgent,
                    method: "POST",
                    contentType: "application/json;charset=UTF-8",
                    body: body
                )
                let res = try await client.send(req)
                if res.statusCode == 401 {
                    await tokenManager.invalidate(isUserToken: true)
                    throw PluginError(code: .unauthorized, message: "Spotify session expired.")
                }
                if res.statusCode == 429 {
                    lastRateLimitError = SpotifyClient.rateLimitError(from: res, operation: "searching Spotify")
                    await client.log(.warning, "Spotify searchDesktop returned HTTP 429 for query: \(query)")
                    continue
                }
                if res.statusCode == 200,
                   Pathfinder.isPersistedQueryNotFound(res.body),
                   !didRefreshHash {
                    didRefreshHash = true
                    if let updatedHash = await hashes.resolve(
                        operationName: "searchDesktop",
                        defaultHash: "",
                        allowBundleDiscovery: true,
                        forceRefresh: true
                    ), !updatedHash.isEmpty {
                        hash = updatedHash
                        if let retryBody = Pathfinder.buildSearchDesktopBody(query: query, limit: 10, sha256Hash: hash) {
                            let retryReq = SpotifyClient.authorizedRequest(
                                url: pfURL,
                                token: accessToken,
                                clientToken: clientToken,
                                userAgent: config.userAgent,
                                method: "POST",
                                contentType: "application/json;charset=UTF-8",
                                body: retryBody
                            )
                            let retryRes = try await client.send(retryReq)
                            if retryRes.statusCode == 429 {
                                lastRateLimitError = SpotifyClient.rateLimitError(from: retryRes, operation: "searching Spotify")
                                continue
                            }
                            if retryRes.statusCode == 200,
                               let json = (try? JSONSerialization.jsonObject(with: retryRes.body)) as? [String: Any],
                               let data = json["data"] as? [String: Any] {
                                let candidates = SpotifyParsers.parseSearchDesktopTracks(data: data)
                                if let best = Self.pickBestTrackMatch(candidates: candidates, input: input) {
                                    return best
                                }
                            }
                        }
                    }
                    continue
                }
                if res.statusCode == 200,
                   let json = (try? JSONSerialization.jsonObject(with: res.body)) as? [String: Any],
                   let data = json["data"] as? [String: Any] {
                    let candidates = SpotifyParsers.parseSearchDesktopTracks(data: data)
                    if let best = Self.pickBestTrackMatch(candidates: candidates, input: input) {
                        return best
                    }
                }
            }
        }

        // 2. Fallback: Web API /v1/search (structured track/artist filters + offline test mocks).
        var webQueries = queries
        if !cleanTitle.isEmpty && !cleanArtist.isEmpty {
            webQueries.insert("track:\"\(cleanTitle)\" artist:\"\(cleanArtist)\"", at: 0)
        }
        for query in webQueries {
            guard let req = SpotifyPlaylistRequests.makeSearchTracksRequest(
                query: query,
                limit: 10,
                token: accessToken,
                clientToken: clientToken,
                userAgent: config.userAgent
            ) else { continue }
            let res = try await client.send(req)
            if res.statusCode == 401 {
                await tokenManager.invalidate(isUserToken: true)
                throw PluginError(code: .unauthorized, message: "Spotify session expired.")
            }
            if res.statusCode == 429 {
                lastRateLimitError = SpotifyClient.rateLimitError(from: res, operation: "searching Spotify")
                await client.log(.warning, "Spotify /v1/search returned HTTP 429 for query: \(query)")
                continue
            }
            if res.statusCode == 403 {
                await client.log(.warning, "Spotify /v1/search returned HTTP 403 for query: \(query)")
                continue
            }
            guard res.statusCode == 200,
                  let json = (try? JSONSerialization.jsonObject(with: res.body)) as? [String: Any],
                  let tracksObj = json["tracks"] as? [String: Any],
                  let items = tracksObj["items"] as? [[String: Any]], !items.isEmpty else {
                continue
            }
            let candidates = items.compactMap(SpotifyParsers.trackRefFromWebAPISearchItem)
            if let best = Self.pickBestTrackMatch(candidates: candidates, input: input) {
                return best
            }
        }
        if let lastRateLimitError {
            throw lastRateLimitError
        }
        return nil
    }

    static func pickBestTrackMatch(candidates: [TrackRef], input: PlaylistAddTrackInput) -> TrackRef? {
        let targetTitle = normalizeSearchText(input.title)
        let targetArtist = normalizeSearchText(input.artist)
        let targetAlbum = normalizeSearchText(input.album ?? "")

        var bestScore = -1
        var bestRef: TrackRef?

        for ref in candidates {
            let normTitle = normalizeSearchText(ref.title)
            let normArtists = normalizeSearchText(ref.artists.joined(separator: " "))
            let normAlbum = normalizeSearchText(ref.album ?? "")

            var score = 0
            if let inputISRC = input.isrc?.lowercased(), let isrc = ref.isrc?.lowercased(), !inputISRC.isEmpty, inputISRC == isrc {
                score += 100
            }
            if normTitle == targetTitle {
                score += 50
            } else if !targetTitle.isEmpty && (normTitle.contains(targetTitle) || targetTitle.contains(normTitle)) {
                score += 25
            }
            if !targetArtist.isEmpty {
                if normArtists == targetArtist || normArtists.contains(targetArtist) || targetArtist.contains(normArtists) {
                    score += 40
                } else {
                    let tokens = targetArtist.split(separator: " ").filter { $0.count >= 2 }
                    if tokens.contains(where: { normArtists.contains(String($0)) }) {
                        score += 20
                    }
                }
            }
            if !targetAlbum.isEmpty && (normAlbum == targetAlbum || normAlbum.contains(targetAlbum)) {
                score += 10
            }
            if let expectedDur = input.durationMs, expectedDur > 0, let actualDur = ref.durationMs, actualDur > 0 {
                let diff = abs(expectedDur - actualDur)
                if diff <= 3000 { score += 15 }
                else if diff <= 8000 { score += 5 }
                else if diff > 25000 { score -= 15 }
            }

            if score > bestScore {
                bestScore = score
                bestRef = ref
            }
        }
        return bestScore >= 25 ? bestRef : nil
    }

    static func normalizeSearchText(_ raw: String) -> String {
        raw.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
