import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import PluginKit

/// Reads full Spotify playlists, albums, and Liked Songs collections (`SPO-6`, `SPO-8`).
struct SpotifyPlaylistReader {
    let client: SpotifyClient
    let tokenManager: TokenManager
    let hashes: PathfinderHashes

    func fetch(target: SpotifyTarget, config: Pathfinder.Config) async throws -> PlaylistFetchResult {
        switch target.kind {
        case .playlist:
            return try await fetchFullPlaylist(id: target.id, config: config)
        case .album:
            return try await fetchFullAlbum(id: target.id, config: config)
        case .collection:
            return try await fetchLikedSongs(config: config)
        }
    }

    func fetchFullPlaylist(id: String, config: Pathfinder.Config) async throws -> PlaylistFetchResult {
        guard let initialURL = Pathfinder.buildPlaylistRequestURL(
            playlistID: id,
            offset: 0,
            limit: Pathfinder.playlistPageLimit,
            sha256Hash: config.fetchPlaylistHash
        ) else {
            throw PluginError(code: .internal, message: "Could not build Pathfinder URL.")
        }

        let initialData = try await client.pathfinderGet(url: initialURL, preferredBootstrapID: id)
        let parsedInitial: SpotifyParsers.ParsedPlaylistPage
        do {
            parsedInitial = try SpotifyParsers.parsePlaylistInitial(data: initialData, requestedID: id)
        } catch let pErr as PluginError {
            if pErr.code == .apiChanged {
                await client.markAPIChanged(pErr.message)
            }
            throw pErr
        }
        await client.logWarnings(parsedInitial.warnings)

        let (allTracks, hitCap) = try await collectPaginatedTracks(
            initial: parsedInitial,
            kindLabel: "playlist",
            preferredBootstrapID: id,
            buildURL: { offset in
                Pathfinder.buildPlaylistRequestURL(
                    playlistID: id,
                    offset: offset,
                    limit: Pathfinder.playlistPageLimit,
                    sha256Hash: config.fetchPlaylistHash
                )
            },
            parseContinuation: { pageData in
                try SpotifyParsers.parsePlaylistContinuation(data: pageData)
            }
        )
        if hitCap {
            await client.log(.warning, "Spotify playlist exceeded 10,000 tracks; truncated to 10,000.")
        }

        return makeFetchResult(parsedInitial: parsedInitial, tracks: allTracks)
    }

    func fetchFullAlbum(id: String, config: Pathfinder.Config) async throws -> PlaylistFetchResult {
        guard let initialURL = Pathfinder.buildAlbumRequestURL(
            albumID: id,
            offset: 0,
            limit: Pathfinder.albumPageLimit,
            sha256Hash: config.getAlbumHash
        ) else {
            throw PluginError(code: .internal, message: "Could not build Pathfinder album URL.")
        }

        let initialData = try await client.pathfinderGet(url: initialURL, preferredBootstrapID: nil)
        let parsedInitial: SpotifyParsers.ParsedPlaylistPage
        do {
            parsedInitial = try SpotifyParsers.parseAlbumInitial(data: initialData, requestedID: id)
        } catch let pErr as PluginError {
            if pErr.code == .apiChanged {
                await client.markAPIChanged(pErr.message)
            }
            throw pErr
        }
        await client.logWarnings(parsedInitial.warnings)

        let albumReleaseDate = parsedInitial.tracks.first?.releaseDate
        let (allTracks, _) = try await collectPaginatedTracks(
            initial: parsedInitial,
            kindLabel: "album",
            preferredBootstrapID: nil,
            buildURL: { offset in
                Pathfinder.buildAlbumRequestURL(
                    albumID: id,
                    offset: offset,
                    limit: Pathfinder.albumPageLimit,
                    sha256Hash: config.getAlbumHash
                )
            },
            parseContinuation: { pageData in
                try SpotifyParsers.parseAlbumContinuation(
                    data: pageData,
                    albumName: parsedInitial.title,
                    albumArtist: parsedInitial.owner,
                    artworkURL: parsedInitial.artworkURL,
                    releaseDate: albumReleaseDate
                )
            }
        )

        return makeFetchResult(parsedInitial: parsedInitial, tracks: allTracks)
    }

    func fetchLikedSongs(config: Pathfinder.Config) async throws -> PlaylistFetchResult {
        let creds = try await tokenManager.getUserWriteCredentials()
        let owner = await tokenManager.currentUserSession()?.displayName
        var allTracks: [TrackRef] = []

        // 1. Try Pathfinder `fetchLibraryTracks` when hash is available.
        if var hash = await hashes.resolve(operationName: "fetchLibraryTracks", defaultHash: "", allowBundleDiscovery: true),
           !hash.isEmpty {
            var offset = 0
            var pageCount = 0
            var didRefresh = false
            while pageCount < Pathfinder.maxPages && allTracks.count < 10_000 {
                try Task.checkCancellation()
                pageCount += 1
                var parsedPage: SpotifyParsers.ParsedTracksPage?
                var sawNotFound = false
                for base in [Pathfinder.mutationEndpointV2, Pathfinder.endpoint] {
                    guard let pageURL = Pathfinder.buildFetchLibraryTracksURL(
                        offset: offset,
                        limit: 50,
                        sha256Hash: hash,
                        endpointBase: base
                    ) else { continue }
                    let req = SpotifyClient.authorizedRequest(
                        url: pageURL,
                        token: creds.accessToken,
                        clientToken: creds.clientToken,
                        userAgent: config.userAgent
                    )
                    let resp = try await client.send(req)
                    if resp.statusCode == 401 {
                        await tokenManager.invalidate(isUserToken: true)
                        throw PluginError(code: .unauthorized, message: "Spotify session expired.")
                    }
                    guard (200..<300).contains(resp.statusCode),
                          let json = (try? JSONSerialization.jsonObject(with: resp.body)) as? [String: Any] else { continue }
                    if let errors = json["errors"] as? [[String: Any]], !errors.isEmpty {
                        if errors.contains(where: { ($0["message"] as? String) == "PersistedQueryNotFound" }) {
                            sawNotFound = true
                        }
                        continue
                    }
                    if let data = json["data"] as? [String: Any],
                       let parsed = try? SpotifyParsers.parseLibraryTracksPage(data: data) {
                        parsedPage = parsed
                        break
                    }
                }
                if parsedPage == nil && sawNotFound && !didRefresh {
                    didRefresh = true
                    if let fresh = await hashes.resolve(operationName: "fetchLibraryTracks", defaultHash: "", allowBundleDiscovery: true, forceRefresh: true),
                       !fresh.isEmpty {
                        hash = fresh
                        pageCount -= 1
                        continue
                    }
                }
                guard let parsedPage else { break }
                allTracks.append(contentsOf: parsedPage.tracks)
                guard let nextOffset = parsedPage.nextOffset else { break }
                offset = nextOffset
            }
        }

        // 2. Fallback: Web API `/v1/me/tracks` if Pathfinder `fetchLibraryTracks` produced nothing.
        if allTracks.isEmpty {
            var nextURL = SpotifyPlaylistRequests.makeMeTracksURL(offset: 0, limit: 50)
            var pageCount = 0
            while let url = nextURL, pageCount < Pathfinder.maxPages && allTracks.count < 10_000 {
                try Task.checkCancellation()
                pageCount += 1
                let req = SpotifyClient.authorizedRequest(
                    url: url,
                    token: creds.accessToken,
                    clientToken: creds.clientToken,
                    userAgent: config.userAgent
                )
                let resp = try await client.send(req)
                if resp.statusCode == 401 {
                    await tokenManager.invalidate(isUserToken: true)
                    throw PluginError(code: .unauthorized, message: "Spotify session expired.")
                }
                guard (200..<300).contains(resp.statusCode),
                      let json = (try? JSONSerialization.jsonObject(with: resp.body)) as? [String: Any],
                      let rawItems = json["items"] as? [[String: Any]] else {
                    if allTracks.isEmpty {
                        throw PluginError(code: .network, message: "Could not read Spotify Liked Songs (HTTP \(resp.statusCode)).")
                    }
                    break
                }
                for entry in rawItems {
                    if let trackObj = entry["track"] as? [String: Any],
                       let ref = SpotifyParsers.trackRefFromWebAPISearchItem(trackObj) {
                        allTracks.append(ref)
                    }
                }
                nextURL = (json["next"] as? String).flatMap(URL.init(string:))
            }
        }

        let revision = SpotifyParsers.computeRevision(title: "Liked Songs", trackIDs: allTracks.map(\.sourceID))
        let playlist = Playlist(
            source: "spotify",
            sourceID: "collection-tracks",
            title: "Liked Songs",
            owner: owner,
            artworkURL: nil,
            revision: revision
        )
        return PlaylistFetchResult(playlist: playlist, tracks: allTracks)
    }

    // MARK: - Helpers

    private func collectPaginatedTracks(
        initial: SpotifyParsers.ParsedPlaylistPage,
        kindLabel: String,
        preferredBootstrapID: String?,
        buildURL: (Int) -> URL?,
        parseContinuation: ([String: Any]) throws -> SpotifyParsers.ParsedTracksPage
    ) async throws -> (tracks: [TrackRef], hitCap: Bool) {
        var allTracks = initial.tracks
        var nextOffset = initial.nextOffset
        var pagesFetched = 1

        // Single request at a time, capped at 100 pages / 10,000 tracks (`SPO-6`).
        while let offset = nextOffset, pagesFetched < Pathfinder.maxPages, allTracks.count < 10_000 {
            try Task.checkCancellation()
            pagesFetched += 1

            guard let pageURL = buildURL(offset) else { break }
            let pageData = try await client.pathfinderGet(url: pageURL, preferredBootstrapID: preferredBootstrapID)
            let page = try parseContinuation(pageData)
            await client.logWarnings(page.warnings)

            let remaining = 10_000 - allTracks.count
            if page.tracks.count > remaining {
                allTracks.append(contentsOf: page.tracks.prefix(remaining))
                await client.log(.warning, "Spotify \(kindLabel) exceeded 10,000 tracks; truncated to 10,000.")
                nextOffset = nil
                return (allTracks, false)
            }
            allTracks.append(contentsOf: page.tracks)
            nextOffset = page.nextOffset
        }

        return (allTracks, nextOffset != nil && allTracks.count >= 10_000)
    }

    private func makeFetchResult(
        parsedInitial: SpotifyParsers.ParsedPlaylistPage,
        tracks: [TrackRef]
    ) -> PlaylistFetchResult {
        let revision = SpotifyParsers.computeRevision(title: parsedInitial.title, trackIDs: tracks.map(\.sourceID))
        let playlist = Playlist(
            source: "spotify",
            sourceID: parsedInitial.sourceID,
            title: parsedInitial.title,
            owner: parsedInitial.owner,
            artworkURL: parsedInitial.artworkURL,
            revision: revision,
            description: parsedInitial.description,
            ownerURL: parsedInitial.ownerURL
        )
        return PlaylistFetchResult(playlist: playlist, tracks: tracks)
    }
}
