import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import PluginKit

/// Browses the signed-in Spotify user's playlists via libraryV3, Web API fallback, and spclient rootlist.
struct SpotifyLibraryBrowser: Sendable {
    let client: SpotifyClient
    let tokenManager: TokenManager
    let hashes: PathfinderHashes
    let account: SpotifyAccount
    let reader: SpotifyPlaylistReader

    func listUserPlaylists(config: Pathfinder.Config) async throws -> [RemotePlaylistSummary] {
        try Task.checkCancellation()
        let creds = try await tokenManager.getUserWriteCredentials()
        let currentSession = await tokenManager.currentUserSession()
        let currentUsername = await account.resolveCanonicalUsername(
            accessToken: creds.accessToken,
            clientToken: creds.clientToken,
            userAgent: config.userAgent
        )
        let currentDisplayName = currentSession?.displayName

        var collected: [RemotePlaylistSummary] = []
        var seenIDs = Set<String>()

        func appendUnique(_ items: [RemotePlaylistSummary]) {
            for item in items where seenIDs.insert(item.id).inserted {
                collected.append(item)
            }
        }

        // 1. Primary: Pathfinder `libraryV3` (exact `open.spotify.com` left sidebar Your Library › Playlists feed,
        //    including folders & Liked Songs). Uses hashes captured by WebView or discovered in open.spotify.com JS bundles.
        if let pfItems = try await fetchViaLibraryV3(
            accessToken: creds.accessToken,
            clientToken: creds.clientToken,
            userAgent: config.userAgent,
            currentUsername: currentUsername,
            currentDisplayName: currentDisplayName
        ), !pfItems.isEmpty {
            appendUnique(pfItems)
            await client.log(.info, "Spotify libraryV3 returned \(collected.count) sidebar playlist(s).")
        }

        // 2. Fallback or fast track-count/ownership enrichment: Web API `/v1/me/playlists` (+ `/v1/me/tracks?limit=1`).
        let needsWebAPIForList = collected.isEmpty
        let needsTrackCountEnrich = collected.contains { !$0.isLikedSongs && $0.trackCount == nil }
        var webAPIError: PluginError?
        if needsWebAPIForList || needsTrackCountEnrich {
            do {
                let webItems = try await fetchViaWebAPI(
                    accessToken: creds.accessToken,
                    clientToken: creds.clientToken,
                    userAgent: config.userAgent,
                    currentUsername: currentUsername,
                    currentDisplayName: currentDisplayName,
                    retryOnRateLimit: needsWebAPIForList,
                    maxPages: needsWebAPIForList ? 20 : 4
                )
                if needsWebAPIForList {
                    appendUnique(webItems)
                } else {
                    let webByID = Dictionary(webItems.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                    for i in collected.indices {
                        guard let match = webByID[collected[i].id] else { continue }
                        if collected[i].trackCount == nil { collected[i].trackCount = match.trackCount }
                        if collected[i].owner == nil { collected[i].owner = match.owner }
                        if collected[i].isOwned == nil { collected[i].isOwned = match.isOwned }
                    }
                }
            } catch let pErr as PluginError {
                if pErr.code == .unauthorized && needsWebAPIForList { throw pErr }
                webAPIError = pErr
                await client.log(.warning, "Spotify /v1/me/playlists failed: \(pErr.message)")
            }
        }

        // Ensure Liked Songs (`collection/tracks`) is always included (with track count) if available.
        if !seenIDs.contains("collection-tracks"),
           let likedSummary = await fetchLikedSongsSummaryViaWebAPI(
            accessToken: creds.accessToken,
            clientToken: creds.clientToken,
            userAgent: config.userAgent,
            currentDisplayName: currentDisplayName
           ) {
            seenIDs.insert(likedSummary.id)
            collected.insert(likedSummary, at: 0)
        } else if let idx = collected.firstIndex(where: { $0.id == "collection-tracks" }),
                  collected[idx].trackCount == nil,
                  let likedSummary = await fetchLikedSongsSummaryViaWebAPI(
                    accessToken: creds.accessToken,
                    clientToken: creds.clientToken,
                    userAgent: config.userAgent,
                    currentDisplayName: currentDisplayName
                  ) {
            collected[idx].trackCount = likedSummary.trackCount
        }

        // 3. Final list fallback: spclient rootlist (`spclient.wg.spotify.com/playlist/v2/user/<username>/rootlist`)
        if collected.isEmpty {
            let rootlistItems = await fetchViaSpClientRootlist(
                accessToken: creds.accessToken,
                clientToken: creds.clientToken,
                config: config,
                currentUsername: currentUsername,
                currentDisplayName: currentDisplayName
            )
            appendUnique(rootlistItems)
            if !collected.isEmpty {
                await client.log(.info, "Spotify spclient rootlist returned \(collected.count) playlist(s).")
            } else if let webAPIError {
                throw webAPIError
            }
        }

        return RemotePlaylistSummary.sortedForDisplay(collected)
    }

    // MARK: - Backends

    private func fetchViaLibraryV3(
        accessToken: String,
        clientToken: String?,
        userAgent: String,
        currentUsername: String?,
        currentDisplayName: String?
    ) async throws -> [RemotePlaylistSummary]? {
        guard var hash = await hashes.resolve(
            operationName: "libraryV3",
            defaultHash: "",
            allowBundleDiscovery: true
        ), !hash.isEmpty else {
            return nil
        }

        var items: [RemotePlaylistSummary] = []
        var offset = 0
        var pageCount = 0
        var didRefreshHash = false

        while pageCount < 20 {
            try Task.checkCancellation()
            pageCount += 1

            var pageResponse: SpotifyParsers.ParsedUserPlaylistsPage?
            var sawNotFoundHash = false

            for base in [Pathfinder.mutationEndpointV2, Pathfinder.endpoint] {
                guard let url = Pathfinder.buildLibraryV3URL(
                    offset: offset,
                    limit: 50,
                    sha256Hash: hash,
                    endpointBase: base
                ) else { continue }
                let req = SpotifyClient.authorizedRequest(
                    url: url,
                    token: accessToken,
                    clientToken: clientToken,
                    userAgent: userAgent
                )
                let resp = try await client.send(req)
                if resp.statusCode == 401 {
                    await tokenManager.invalidate(isUserToken: true)
                    throw PluginError(code: .unauthorized, message: "Spotify session expired.")
                }
                if resp.statusCode == 429 {
                    let retryAfter = min(30, max(1, resp.headerValue("Retry-After").flatMap(Int.init) ?? 2))
                    throw PluginError(code: .rateLimited, message: "Spotify rate-limited requests (HTTP 429).", retryAfterSeconds: retryAfter)
                }
                guard (200..<300).contains(resp.statusCode),
                      let json = (try? JSONSerialization.jsonObject(with: resp.body)) as? [String: Any] else {
                    continue
                }
                if let errors = json["errors"] as? [[String: Any]], !errors.isEmpty {
                    let msg = errors.compactMap { $0["message"] as? String }.joined(separator: "; ")
                    if msg.contains("PersistedQueryNotFound") {
                        sawNotFoundHash = true
                    }
                    await client.log(.warning, "Spotify libraryV3 (\(base)) error: \(msg)")
                    continue
                }
                if let data = json["data"] as? [String: Any],
                   let parsed = try? SpotifyParsers.parseLibraryV3PlaylistsPage(
                    data: data,
                    currentUsername: currentUsername,
                    currentDisplayName: currentDisplayName
                   ) {
                    pageResponse = parsed
                    break
                }
            }

            if pageResponse == nil && sawNotFoundHash && !didRefreshHash {
                didRefreshHash = true
                if let freshHash = await hashes.resolve(
                    operationName: "libraryV3",
                    defaultHash: "",
                    allowBundleDiscovery: true,
                    forceRefresh: true
                ), !freshHash.isEmpty {
                    hash = freshHash
                    pageCount -= 1
                    continue
                }
            }

            guard let pageResponse else {
                return items.isEmpty ? nil : items
            }
            items.append(contentsOf: pageResponse.playlists)
            guard let nextOffset = pageResponse.nextOffset else { break }
            offset = nextOffset
        }
        return items
    }

    private func fetchViaWebAPI(
        accessToken: String,
        clientToken: String?,
        userAgent: String,
        currentUsername: String?,
        currentDisplayName: String?,
        retryOnRateLimit: Bool = true,
        maxPages: Int = 20
    ) async throws -> [RemotePlaylistSummary] {
        var nextURL = SpotifyPlaylistRequests.makeMePlaylistsURL(offset: 0, limit: 50)
        var collected: [RemotePlaylistSummary] = []
        var pageCount = 0

        while let url = nextURL, pageCount < maxPages {
            try Task.checkCancellation()
            pageCount += 1

            var rateLimitAttempts = 0
            var pageData: Data?
            while pageData == nil {
                try Task.checkCancellation()
                let req = SpotifyClient.authorizedRequest(
                    url: url,
                    token: accessToken,
                    clientToken: clientToken,
                    userAgent: userAgent
                )
                let resp = try await client.send(req)
                if resp.statusCode == 401 {
                    await tokenManager.invalidate(isUserToken: true)
                    throw PluginError(code: .unauthorized, message: "Spotify session expired.")
                }
                if resp.statusCode == 429 {
                    rateLimitAttempts += 1
                    let retryAfter = min(30, max(1, resp.headerValue("Retry-After").flatMap(Int.init) ?? 2))
                    if retryOnRateLimit && rateLimitAttempts <= 2 {
                        try await Task.sleep(nanoseconds: UInt64(retryAfter) * 1_000_000_000)
                        continue
                    }
                    throw PluginError(code: .rateLimited, message: "Spotify rate-limited requests (HTTP 429).", retryAfterSeconds: retryAfter)
                }
                guard (200..<300).contains(resp.statusCode) else {
                    throw PluginError(code: .network, message: "Spotify playlists returned HTTP \(resp.statusCode).")
                }
                pageData = resp.body
            }

            if let data = pageData {
                let page = try SpotifyParsers.parseMePlaylistsPage(
                    data: data,
                    currentUsername: currentUsername,
                    currentDisplayName: currentDisplayName
                )
                collected.append(contentsOf: page.playlists)
                nextURL = page.nextURL
            }
        }
        return collected
    }

    private func fetchLikedSongsSummaryViaWebAPI(
        accessToken: String,
        clientToken: String?,
        userAgent: String,
        currentDisplayName: String?
    ) async -> RemotePlaylistSummary? {
        guard let url = SpotifyPlaylistRequests.makeMeTracksURL(offset: 0, limit: 1),
              let likedURL = URL(string: "https://open.spotify.com/collection/tracks") else {
            return nil
        }
        let req = SpotifyClient.authorizedRequest(
            url: url,
            token: accessToken,
            clientToken: clientToken,
            userAgent: userAgent
        )
        guard let resp = try? await client.send(req),
              (200..<300).contains(resp.statusCode),
              let json = (try? JSONSerialization.jsonObject(with: resp.body)) as? [String: Any],
              let total = (json["total"] as? NSNumber)?.intValue,
              total > 0 else {
            return nil
        }
        return RemotePlaylistSummary(
            id: "collection-tracks",
            title: "Liked Songs",
            owner: currentDisplayName,
            trackCount: total,
            artworkURL: nil,
            url: likedURL,
            isLikedSongs: true,
            isOwned: true
        )
    }

    private func fetchViaSpClientRootlist(
        accessToken: String,
        clientToken: String?,
        config: Pathfinder.Config,
        currentUsername: String?,
        currentDisplayName: String?
    ) async -> [RemotePlaylistSummary] {
        guard let username = currentUsername, !username.isEmpty else {
            return []
        }
        let encodedUser = username.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? username
        guard let rootURL = URL(string: "\(SpotifyPlaylistRequests.spclientRootlistBase)/\(encodedUser)/rootlist?decorate=attributes") else {
            return []
        }
        let req = SpotifyClient.authorizedRequest(
            url: rootURL,
            token: accessToken,
            clientToken: clientToken,
            userAgent: config.userAgent
        )
        guard let resp = try? await client.send(req),
              (200..<300).contains(resp.statusCode),
              let json = (try? JSONSerialization.jsonObject(with: resp.body)) as? [String: Any],
              let contents = json["contents"] as? [String: Any],
              let items = contents["items"] as? [[String: Any]] else {
            return []
        }

        var playlistIDs: [String] = []
        var seen = Set<String>()
        for entry in items {
            guard let uri = entry["uri"] as? String, uri.hasPrefix("spotify:playlist:") else { continue }
            let pid = SpotifyURL.idFromURI(uri)
            if SpotifyURL.isValidSpotifyID(pid), seen.insert(pid).inserted {
                playlistIDs.append(pid)
            }
        }
        guard !playlistIDs.isEmpty else { return [] }

        let limit = min(playlistIDs.count, 100)
        let targetIDs = Array(playlistIDs.prefix(limit))
        let maxWorkers = min(min(4, max(1, ProcessInfo.processInfo.activeProcessorCount)), targetIDs.count)
        var summaries = [RemotePlaylistSummary?](repeating: nil, count: targetIDs.count)

        await withTaskGroup(of: (Int, RemotePlaylistSummary?).self) { group in
            var nextIdx = 0
            func submit(_ i: Int) {
                let pid = targetIDs[i]
                group.addTask {
                    guard let plURL = URL(string: "https://open.spotify.com/playlist/\(pid)") else {
                        return (i, nil)
                    }
                    guard let fetched = try? await reader.fetchFullPlaylist(id: pid, config: config) else {
                        return (i, nil)
                    }
                    let isOwned: Bool? = {
                        if let o = fetched.playlist.owner {
                            if o.caseInsensitiveCompare(username) == .orderedSame { return true }
                            if let cd = currentDisplayName, o.caseInsensitiveCompare(cd) == .orderedSame { return true }
                            return false
                        }
                        return nil
                    }()
                    return (i, RemotePlaylistSummary(
                        id: pid,
                        title: fetched.playlist.title,
                        owner: fetched.playlist.owner,
                        trackCount: fetched.tracks.count,
                        artworkURL: fetched.playlist.artworkURL,
                        url: plURL,
                        isLikedSongs: false,
                        isOwned: isOwned
                    ))
                }
            }
            for _ in 0..<maxWorkers {
                let i = nextIdx
                nextIdx += 1
                submit(i)
            }
            for await (i, summary) in group {
                summaries[i] = summary
                if nextIdx < targetIDs.count {
                    let nxt = nextIdx
                    nextIdx += 1
                    submit(nxt)
                }
            }
        }
        return summaries.compactMap { $0 }
    }
}
