import Foundation
import PluginKit

/// Reads YouTube Music playlists, albums, continuations, and the signed-in user's playlist library.
struct YTMusicBrowseReader: Sendable {
    private let client: InnerTubeClient

    init(client: InnerTubeClient) {
        self.client = client
    }

    func fetchPlaylist(url: URL) async throws -> PlaylistFetchResult {
        try Task.checkCancellation()
        let target = try YouTubeMusicURL.parse(url.absoluteString)
        let session = await client.currentSession()
        var clientCfg = try await client.clientConfig()

        let initial = try await client.postAPI(
            endpoint: "browse",
            payload: ["browseId": target.browseID],
            clientConfig: clientCfg,
            session: session,
            allowAnonymousRetryOnConfig: true
        )
        clientCfg = initial.clientConfig

        let firstPage: ParsedBrowsePage
        do {
            firstPage = try YTMusicBrowseParser.parseBrowseInitial(data: initial.data, target: target)
        } catch let err as PluginError where err.code == .notFound {
            firstPage = try await recoverSignedInBrowse(
                initialData: initial.data,
                initialError: err,
                target: target,
                session: session,
                clientConfig: &clientCfg
            )
        }

        let headerInfo = YTMusicBrowseParser.headerInfo(from: firstPage, target: target)
        var allTracks = firstPage.tracks
        var continuation = firstPage.continuationToken
        var pageCount = 1

        while let token = continuation, !token.isEmpty {
            try Task.checkCancellation()
            if pageCount >= InnerTube.maxPages {
                await client.log(.warning, "YouTube Music playlist reached 100 pages (10,000 tracks); truncating.")
                break
            }
            let page = try await client.postAPI(
                endpoint: "browse",
                payload: ["continuation": token],
                clientConfig: clientCfg,
                session: session,
                allowAnonymousRetryOnConfig: true
            )
            clientCfg = page.clientConfig
            let nextPage = try YTMusicBrowseParser.parseBrowseContinuation(
                data: page.data,
                target: target,
                headerInfo: headerInfo,
                trackIndexOffset: allTracks.count
            )
            allTracks.append(contentsOf: nextPage.tracks)
            continuation = nextPage.continuationToken
            pageCount += 1
        }

        let revision = YTMusicBrowseParser.computeRevision(
            title: firstPage.title,
            trackIDs: allTracks.map(\.sourceID)
        )
        let playlist = Playlist(
            source: "youtube-music",
            sourceID: target.id,
            title: firstPage.title,
            owner: firstPage.owner,
            artworkURL: firstPage.artworkURL,
            revision: revision,
            description: firstPage.description
        )

        await client.clearAPIChangedIfNeeded()
        return PlaylistFetchResult(playlist: playlist, tracks: allTracks)
    }

    func listUserPlaylists() async throws -> [RemotePlaylistSummary] {
        try Task.checkCancellation()
        let session = try await client.requireSession()
        var clientCfg = try await client.clientConfig()
        let displayName = session.displayName

        var collected: [RemotePlaylistSummary] = []
        var seenIDs = Set<String>()

        func appendBrowseFeed(browseID: String, requireAuthenticated: Bool) async throws {
            let initial = try await client.postAPI(
                endpoint: "browse",
                payload: ["browseId": browseID],
                clientConfig: clientCfg,
                session: session,
                allowAnonymousRetryOnConfig: false
            )
            clientCfg = initial.clientConfig
            if YTMusicJSON.isLoggedOutResponse(data: initial.data) {
                if requireAuthenticated {
                    throw PluginError(code: .unauthorized, message: "YouTube Music session expired.")
                }
                return
            }

            let firstPage = try YTMusicLibraryParser.parseUserPlaylistsInitial(data: initial.data, currentDisplayName: displayName)
            for item in firstPage.playlists where seenIDs.insert(item.id).inserted {
                collected.append(item)
            }

            var continuation = firstPage.continuationToken
            var pageCount = 1
            while let token = continuation, !token.isEmpty, pageCount < 20 {
                try Task.checkCancellation()
                pageCount += 1
                let page = try await client.postAPI(
                    endpoint: "browse",
                    payload: ["continuation": token],
                    clientConfig: clientCfg,
                    session: session,
                    allowAnonymousRetryOnConfig: false
                )
                clientCfg = page.clientConfig
                let nextPage = try YTMusicLibraryParser.parseUserPlaylistsContinuation(data: page.data, currentDisplayName: displayName)
                for item in nextPage.playlists where seenIDs.insert(item.id).inserted {
                    collected.append(item)
                }
                continuation = nextPage.continuationToken
            }
        }

        try await appendBrowseFeed(browseID: "FEmusic_liked_playlists", requireAuthenticated: true)

        if collected.isEmpty || !seenIDs.contains("LM") {
            try? await appendBrowseFeed(browseID: "FEmusic_library_landing", requireAuthenticated: false)
        }

        // Fallback to `/library/playlists` HTML when InnerTube omits items or delegated channel info.
        var htmlSawLoggedOut = false
        if (collected.isEmpty || !seenIDs.contains("LM")), let cookieHeader = session.cookieHeader {
            if let html = await client.fetchBrowseHTML(
                path: "/library/playlists",
                cookieHeader: cookieHeader,
                authUser: session.authUser ?? clientCfg.sessionIndex,
                delegatedSessionID: clientCfg.delegatedSessionID ?? session.delegatedSessionID
            ) {
                htmlSawLoggedOut = YTMusicJSON.isHTMLPageLoggedOut(html)
                if let pageCfg = try? InnerTube.extractClientConfig(fromHTML: html, fallbackClientVersion: await client.clientVersion) {
                    var updatedCfg = false
                    if clientCfg.delegatedSessionID == nil, let del = pageCfg.delegatedSessionID {
                        clientCfg.delegatedSessionID = del
                        updatedCfg = true
                    }
                    if clientCfg.sessionIndex == nil, let idx = pageCfg.sessionIndex {
                        clientCfg.sessionIndex = idx
                        updatedCfg = true
                    }
                    if let loggedIn = pageCfg.loggedIn {
                        clientCfg.loggedIn = loggedIn
                    }
                    if updatedCfg && collected.isEmpty {
                        try? await appendBrowseFeed(browseID: "FEmusic_liked_playlists", requireAuthenticated: false)
                    }
                }
                if let htmlPage = YTMusicLibraryParser.parseLibraryHTMLPlaylists(html: html, currentDisplayName: displayName) {
                    for item in htmlPage.playlists where seenIDs.insert(item.id).inserted {
                        collected.append(item)
                    }
                }
            }
        }

        // Always include the user's "Liked Music" auto-playlist (`list=LM` / `VLLM`) and enrich its track count.
        if !seenIDs.contains("LM") || collected.first(where: { $0.id == "LM" })?.trackCount == nil {
            for likesBrowseID in ["VLLM", "FEmusic_liked_videos"] {
                guard let likesResp = try? await client.postAPI(
                    endpoint: "browse",
                    payload: ["browseId": likesBrowseID],
                    clientConfig: clientCfg,
                    session: session,
                    allowAnonymousRetryOnConfig: false
                ),
                let likesSummary = YTMusicLibraryParser.parseLikedMusicSummary(data: likesResp.data, currentDisplayName: displayName) else {
                    continue
                }
                clientCfg = likesResp.clientConfig
                if let idx = collected.firstIndex(where: { $0.id == "LM" }) {
                    if collected[idx].trackCount == nil { collected[idx].trackCount = likesSummary.trackCount }
                    if collected[idx].artworkURL == nil { collected[idx].artworkURL = likesSummary.artworkURL }
                    collected[idx].isLikedSongs = true
                    collected[idx].isOwned = true
                } else {
                    seenIDs.insert(likesSummary.id)
                    collected.insert(likesSummary, at: 0)
                }
                break
            }
        }

        if collected.isEmpty && (clientCfg.loggedIn == false || htmlSawLoggedOut) {
            throw PluginError(code: .unauthorized, message: "YouTube Music session expired.")
        }

        await enrichMissingSummaries(in: &collected, clientConfig: clientCfg, session: session)
        await client.log(.info, "YouTube Music listUserPlaylists found \(collected.count) playlists.")
        return RemotePlaylistSummary.sortedForDisplay(collected)
    }

    // MARK: - Helpers

    private func recoverSignedInBrowse(
        initialData: Data,
        initialError: PluginError,
        target: YouTubeMusicTarget,
        session: YTMusicUserSession?,
        clientConfig: inout InnerTubeClientConfig
    ) async throws -> ParsedBrowsePage {
        if YTMusicJSON.isLoggedOutResponse(data: initialData) {
            throw PluginError(code: .unauthorized, message: "YouTube Music session expired.")
        }
        guard session?.isSignedIn == true else {
            throw initialError
        }

        // Refresh client config once (updates DELEGATED_SESSION_ID / SESSION_INDEX / VISITOR_DATA) and retry browse.
        if let refreshedCfg = try? await client.clientConfig(forceRefresh: true) {
            clientConfig = refreshedCfg
            if let retryResp = try? await client.postAPI(
                endpoint: "browse",
                payload: ["browseId": target.browseID],
                clientConfig: refreshedCfg,
                session: session,
                allowAnonymousRetryOnConfig: false
            ) {
                if let parsed = try? YTMusicBrowseParser.parseBrowseInitial(data: retryResp.data, target: target) {
                    clientConfig = retryResp.clientConfig
                    return parsed
                }
                if YTMusicJSON.isLoggedOutResponse(data: retryResp.data) {
                    throw PluginError(code: .unauthorized, message: "YouTube Music session expired.")
                }
            }
        }

        // Final signed-in HTML check on music.youtube.com/playlist?list=... (detects expired session vs truly private/missing).
        if let cookieHeader = session?.cookieHeader {
            let path = (target.kind == .album && target.browseID.hasPrefix("MPREb_"))
                ? "/browse/\(target.browseID)"
                : "/playlist?list=\(target.id)"
            if let html = await client.fetchBrowseHTML(
                path: path,
                cookieHeader: cookieHeader,
                authUser: session?.authUser ?? clientConfig.sessionIndex,
                delegatedSessionID: clientConfig.delegatedSessionID ?? session?.delegatedSessionID
            ) {
                if YTMusicJSON.isHTMLPageLoggedOut(html) {
                    throw PluginError(code: .unauthorized, message: "YouTube Music session expired.")
                }
                if let htmlPage = YTMusicBrowseParser.parsePlaylistHTML(html: html, target: target) {
                    return htmlPage
                }
            }
        }
        throw initialError
    }

    private func enrichMissingSummaries(
        in collected: inout [RemotePlaylistSummary],
        clientConfig: InnerTubeClientConfig,
        session: YTMusicUserSession
    ) async {
        let enrichTargets = collected.indices.filter {
            !collected[$0].isLikedSongs && (collected[$0].trackCount == nil || collected[$0].isOwned == nil)
        }.prefix(12)
        guard !enrichTargets.isEmpty else { return }

        let pairs = enrichTargets.map { ($0, collected[$0].id) }
        let displayName = session.displayName
        let maxWorkers = min(min(6, max(1, ProcessInfo.processInfo.activeProcessorCount)), pairs.count)
        let clientRef = self.client

        var updates: [(Int, RemotePlaylistSummary)] = []
        await withTaskGroup(of: (Int, RemotePlaylistSummary)?.self) { group in
            var cursor = 0
            func submit(_ pair: (Int, String)) {
                let (idx, pid) = pair
                group.addTask {
                    guard let resp = try? await clientRef.postAPI(
                        endpoint: "browse",
                        payload: ["browseId": "VL\(pid)"],
                        clientConfig: clientConfig,
                        session: session,
                        allowAnonymousRetryOnConfig: false
                    ),
                    let summary = YTMusicLibraryParser.parsePlaylistSummaryFromBrowse(id: pid, data: resp.data, currentDisplayName: displayName) else {
                        return nil
                    }
                    return (idx, summary)
                }
            }
            for _ in 0..<maxWorkers {
                submit(pairs[cursor])
                cursor += 1
            }
            for await res in group {
                if let res { updates.append(res) }
                if cursor < pairs.count {
                    submit(pairs[cursor])
                    cursor += 1
                }
            }
        }
        for (idx, enriched) in updates {
            if collected[idx].trackCount == nil { collected[idx].trackCount = enriched.trackCount }
            if collected[idx].isOwned == nil { collected[idx].isOwned = enriched.isOwned }
            if collected[idx].owner == nil { collected[idx].owner = enriched.owner }
        }
    }
}
