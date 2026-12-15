import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import PluginKit

/// Applies authenticated playlist mutations on Spotify via Pathfinder, spclient deltas, and Web API fallbacks.
struct SpotifyPlaylistEditor: Sendable {
    let client: SpotifyClient
    let tokenManager: TokenManager
    let hashes: PathfinderHashes
    let account: SpotifyAccount
    let search: SpotifyTrackSearch

    func reorder(request: PlaylistReorderRequest, config: Pathfinder.Config) async throws {
        try Task.checkCancellation()
        guard !request.playlistID.isEmpty else {
            throw PluginError(code: .unsupported, message: "Missing Spotify playlist ID.")
        }

        let creds = try await tokenManager.getUserWriteCredentials()

        if !request.movedItemUIDs.isEmpty,
           let v2URL = URL(string: Pathfinder.mutationEndpointV2),
           let v1URL = URL(string: Pathfinder.endpoint) {
            let initialHash = await hashes.resolve(
                operationName: "moveItemsInPlaylist",
                defaultHash: config.moveItemsInPlaylistHash,
                allowBundleDiscovery: true
            ) ?? config.moveItemsInPlaylistHash

            var attemptedHashes = [initialHash]
            var idx = 0
            while idx < attemptedHashes.count {
                let hash = attemptedHashes[idx]
                idx += 1
                guard let body = Pathfinder.buildMoveItemsBody(request: request, sha256Hash: hash) else { continue }
                var sawNotFoundHash = false

                for endpointURL in [v2URL, v1URL] {
                    let req = SpotifyClient.authorizedRequest(
                        url: endpointURL,
                        token: creds.accessToken,
                        clientToken: creds.clientToken,
                        userAgent: config.userAgent,
                        method: "POST",
                        contentType: "application/json;charset=UTF-8",
                        body: body
                    )
                    let resp = try await client.send(req)
                    try await client.handleWriteErrors(response: resp, operation: "reordering playlist")
                    if (200..<300).contains(resp.statusCode),
                       let json = (try? JSONSerialization.jsonObject(with: resp.body)) as? [String: Any] {
                        if let errors = json["errors"] as? [[String: Any]], !errors.isEmpty {
                            let msg = errors.compactMap { $0["message"] as? String }.joined(separator: "; ")
                            await client.log(.warning, "Pathfinder moveItemsInPlaylist warning (\(endpointURL.path)): \(msg)")
                            if msg.contains("PersistedQueryNotFound") {
                                sawNotFoundHash = true
                                continue
                            }
                            if msg.localizedCaseInsensitiveContains("permission") || msg.localizedCaseInsensitiveContains("unauthorized") {
                                throw PluginError(code: .unsupported, message: "Order changed manually (local only). Only playlists that you own can be modified on Spotify.")
                            }
                        } else if let moveObj = (json["data"] as? [String: Any])?["moveItemsInPlaylist"] as? [String: Any],
                                  let typename = moveObj["__typename"] as? String,
                                  typename.contains("Error") {
                            await client.log(.warning, "Pathfinder moveItemsInPlaylist union error (\(endpointURL.path)): \(typename)")
                            continue
                        } else {
                            return
                        }
                    } else {
                        let snippet = String(data: resp.body.prefix(200), encoding: .utf8) ?? ""
                        await client.log(.warning, "Pathfinder moveItemsInPlaylist HTTP \(resp.statusCode) (\(endpointURL.path)): \(snippet)")
                    }
                }

                if sawNotFoundHash && attemptedHashes.count == 1,
                   let freshHash = await hashes.resolve(
                    operationName: "moveItemsInPlaylist",
                    defaultHash: "",
                    allowBundleDiscovery: true,
                    forceRefresh: true
                   ), !freshHash.isEmpty && !attemptedHashes.contains(freshHash) {
                    attemptedHashes.append(freshHash)
                }
            }
        }

        // Fallback 1: spclient MOV delta (same transport used for add/remove/rename/cover)
        if request.rangeLength > 0,
           let movReq = SpotifyPlaylistRequests.makeSpClientMoveItemsRequest(
            playlistID: request.playlistID,
            rangeStart: request.rangeStart,
            rangeLength: request.rangeLength,
            insertBefore: request.insertBefore,
            token: creds.accessToken,
            clientToken: creds.clientToken,
            userAgent: config.userAgent
           ) {
            let movResp = try await client.send(movReq)
            try await client.handleWriteErrors(response: movResp, operation: "reordering playlist")
            if (200..<300).contains(movResp.statusCode) {
                if let json = (try? JSONSerialization.jsonObject(with: movResp.body)) as? [String: Any],
                   let errors = json["errors"] as? [[String: Any]], !errors.isEmpty {
                    let msg = errors.compactMap { $0["message"] as? String }.joined(separator: "; ")
                    await client.log(.warning, "spclient MOV warning: \(msg)")
                } else {
                    return
                }
            } else {
                let snippet = String(data: movResp.body.prefix(200), encoding: .utf8) ?? ""
                await client.log(.warning, "spclient MOV returned HTTP \(movResp.statusCode): \(snippet)")
            }
        }

        // Fallback 2: Web API PUT /v1/playlists/{id}/tracks (then /items)
        var lastStatus = 0
        for suffix in ["tracks", "items"] {
            guard let putReq = SpotifyPlaylistRequests.makeWebAPIPutRequest(
                playlistID: request.playlistID,
                pathSuffix: suffix,
                token: creds.accessToken,
                clientToken: creds.clientToken,
                userAgent: config.userAgent,
                rangeStart: request.rangeStart,
                rangeLength: request.rangeLength,
                insertBefore: request.insertBefore
            ) else {
                throw PluginError(code: .internal, message: "Failed to construct Spotify reorder request.")
            }
            let resp = try await client.send(putReq)
            try await client.handleWriteErrors(response: resp, operation: "reordering playlist")
            if (200..<300).contains(resp.statusCode) {
                return
            }
            lastStatus = resp.statusCode
            let snippet = String(data: resp.body.prefix(200), encoding: .utf8) ?? ""
            await client.log(.warning, "Spotify PUT /v1/playlists/\(request.playlistID)/\(suffix) returned HTTP \(resp.statusCode): \(snippet)")
            if !(resp.statusCode == 404 || resp.statusCode == 405) {
                break
            }
        }
        throw PluginError(code: .network, message: "Spotify reorder returned HTTP \(lastStatus).")
    }

    /// Searches Spotify for each input track in bounded parallel batches and appends matching URIs via `spclient`.
    func addTracks(request: PlaylistAddTracksRequest, config: Pathfinder.Config) async throws -> PlaylistAddTracksResult {
        try Task.checkCancellation()
        guard !request.playlistID.isEmpty else {
            throw PluginError(code: .unsupported, message: "Missing Spotify playlist ID.")
        }
        guard !request.tracks.isEmpty else {
            return PlaylistAddTracksResult(added: [], notFoundTitles: [])
        }

        let creds = try await tokenManager.getUserWriteCredentials()
        let searchHash = await hashes.resolve(
            operationName: "searchDesktop",
            defaultHash: config.searchDesktopHash,
            allowBundleDiscovery: true
        ) ?? config.searchDesktopHash

        // Keep concurrency bounded to active cores (max 4) to utilize cores cleanly without triggering Spotify 429s.
        let tracks = request.tracks
        let maxWorkers = min(min(4, max(1, ProcessInfo.processInfo.activeProcessorCount)), tracks.count)
        var matchesByIndex = [TrackRef?](repeating: nil, count: tracks.count)

        try await withThrowingTaskGroup(of: (Int, TrackRef?).self) { group in
            var nextIndex = 0
            for _ in 0..<maxWorkers {
                let idx = nextIndex
                nextIndex += 1
                let input = tracks[idx]
                group.addTask {
                    let match = try await search.searchBestTrack(
                        input: input,
                        accessToken: creds.accessToken,
                        clientToken: creds.clientToken,
                        config: config,
                        preResolvedSearchHash: searchHash
                    )
                    return (idx, match)
                }
            }
            for try await (idx, match) in group {
                matchesByIndex[idx] = match
                if nextIndex < tracks.count {
                    let idxToQueue = nextIndex
                    nextIndex += 1
                    let input = tracks[idxToQueue]
                    group.addTask {
                        let nextMatch = try await search.searchBestTrack(
                            input: input,
                            accessToken: creds.accessToken,
                            clientToken: creds.clientToken,
                            config: config,
                            preResolvedSearchHash: searchHash
                        )
                        return (idxToQueue, nextMatch)
                    }
                }
            }
        }

        var added: [PlaylistAddedTrackResult] = []
        var urisToAdd: [String] = []
        var notFound: [String] = []
        for (index, input) in tracks.enumerated() {
            if let match = matchesByIndex[index], !match.sourceID.isEmpty {
                added.append(PlaylistAddedTrackResult(index: index, matchedTrack: match))
                urisToAdd.append("spotify:track:\(match.sourceID)")
            } else {
                notFound.append(input.title)
            }
        }

        guard !urisToAdd.isEmpty else {
            throw PluginError(code: .notFound, message: "Could not find matching tracks on Spotify.")
        }

        // Spotify allows up to 100 URIs per delta/POST.
        var cursor = 0
        while cursor < urisToAdd.count {
            let chunk = Array(urisToAdd[cursor..<min(cursor + 100, urisToAdd.count)])
            cursor += chunk.count
            try await postAddPlaylistItems(
                playlistID: request.playlistID,
                uris: chunk,
                accessToken: creds.accessToken,
                clientToken: creds.clientToken,
                userAgent: config.userAgent
            )
        }

        return PlaylistAddTracksResult(added: added, notFoundTitles: notFound)
    }

    func removeTracks(request: PlaylistRemoveTracksRequest, config: Pathfinder.Config) async throws {
        try Task.checkCancellation()
        guard !request.playlistID.isEmpty else {
            throw PluginError(code: .unsupported, message: "Missing Spotify playlist ID.")
        }

        let uris: [String] = request.trackIDs.compactMap { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            if trimmed.hasPrefix("spotify:track:") { return trimmed }
            let id = SpotifyURL.idFromURI(trimmed)
            return id.isEmpty ? nil : "spotify:track:\(id)"
        }
        guard !uris.isEmpty || !request.itemUIDs.isEmpty else { return }

        let creds = try await tokenManager.getUserWriteCredentials()

        // Prefer Pathfinder `removeItemsFromPlaylist` with exact occurrence UIDs when a hash is configured or cached.
        // Avoid blocking deletes on live HTML/bundle scraping when uncached; spclient `REM` completes in one request.
        if !request.itemUIDs.isEmpty && request.itemUIDs.count == uris.count,
           let hash = await hashes.resolve(
               operationName: "removeItemsFromPlaylist",
               defaultHash: config.removeItemsFromPlaylistHash,
               allowBundleDiscovery: false
           ),
           !hash.isEmpty,
           let body = Pathfinder.buildRemoveItemsBody(playlistID: request.playlistID, uids: request.itemUIDs, sha256Hash: hash),
           let v2URL = URL(string: Pathfinder.mutationEndpointV2) {
            let req = SpotifyClient.authorizedRequest(
                url: v2URL,
                token: creds.accessToken,
                clientToken: creds.clientToken,
                userAgent: config.userAgent,
                method: "POST",
                contentType: "application/json;charset=UTF-8",
                body: body
            )
            let resp = try await client.send(req)
            try await client.handleWriteErrors(response: resp, operation: "removing tracks")
            if (200..<300).contains(resp.statusCode) {
                if Pathfinder.isPersistedQueryNotFound(resp.body) {
                    await hashes.invalidate("removeItemsFromPlaylist")
                } else if let json = (try? JSONSerialization.jsonObject(with: resp.body)) as? [String: Any],
                          let data = json["data"] as? [String: Any],
                          let payload = data["removeItemsFromPlaylist"] as? [String: Any],
                          (payload["__typename"] as? String) == "RemoveItemsFromPlaylistPayload" {
                    return
                }
            }
        }

        var cursor = 0
        while cursor < uris.count {
            let chunk = Array(uris[cursor..<min(cursor + 100, uris.count)])
            cursor += chunk.count
            try await sendSpClientPlaylistChanges(
                requestBuilder: {
                    SpotifyPlaylistRequests.makeSpClientRemoveItemsRequest(
                        playlistID: request.playlistID,
                        uris: chunk,
                        token: creds.accessToken,
                        clientToken: creds.clientToken,
                        userAgent: config.userAgent
                    )
                },
                operation: "removing tracks",
                fallback: {
                    guard let fallbackReq = SpotifyPlaylistRequests.makeWebAPIRemoveItemsRequest(
                        playlistID: request.playlistID,
                        uris: chunk,
                        token: creds.accessToken,
                        clientToken: creds.clientToken,
                        userAgent: config.userAgent
                    ) else {
                        throw PluginError(code: .internal, message: "Failed to construct Spotify remove-tracks request.")
                    }
                    let resp = try await client.send(fallbackReq)
                    try await client.handleWriteErrors(response: resp, operation: "removing tracks")
                    guard (200..<300).contains(resp.statusCode) else {
                        throw PluginError(code: .network, message: "Spotify remove tracks returned HTTP \(resp.statusCode).")
                    }
                }
            )
        }
    }

    func renamePlaylist(request: PlaylistRenameRequest, config: Pathfinder.Config) async throws {
        try Task.checkCancellation()
        let trimmed = request.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw PluginError(code: .unsupported, message: "Playlist name cannot be empty.")
        }

        let creds = try await tokenManager.getUserWriteCredentials()
        try await sendSpClientPlaylistChanges(
            requestBuilder: {
                SpotifyPlaylistRequests.makeSpClientRenamePlaylistRequest(
                    playlistID: request.playlistID,
                    name: trimmed,
                    token: creds.accessToken,
                    clientToken: creds.clientToken,
                    userAgent: config.userAgent
                )
            },
            operation: "renaming playlists",
            fallback: {
                guard let req = SpotifyPlaylistRequests.makeWebAPIUpdatePlaylistRequest(
                    playlistID: request.playlistID,
                    name: trimmed,
                    token: creds.accessToken,
                    clientToken: creds.clientToken,
                    userAgent: config.userAgent
                ) else {
                    throw PluginError(code: .internal, message: "Failed to construct Spotify rename fallback request.")
                }
                let resp = try await client.send(req)
                try await client.handleWriteErrors(response: resp, operation: "renaming playlists")
                guard (200..<300).contains(resp.statusCode) else {
                    throw PluginError(code: .network, message: "Spotify rename playlist returned HTTP \(resp.statusCode).")
                }
            }
        )
    }

    func setPlaylistDescription(request: PlaylistDescriptionRequest, config: Pathfinder.Config) async throws {
        try Task.checkCancellation()
        let text = request.description.trimmingCharacters(in: .whitespacesAndNewlines)
        let creds = try await tokenManager.getUserWriteCredentials()
        try await sendSpClientPlaylistChanges(
            requestBuilder: {
                SpotifyPlaylistRequests.makeSpClientChangesRequest(
                    playlistID: request.playlistID,
                    ops: [text.isEmpty
                        ? SpotifyPlaylistRequests.updateListAttributesOp(values: [:], cleared: ["DESCRIPTION"])
                        : SpotifyPlaylistRequests.updateListAttributesOp(values: ["description": text])],
                    token: creds.accessToken,
                    clientToken: creds.clientToken,
                    userAgent: config.userAgent
                )
            },
            operation: "editing playlist descriptions",
            fallback: {
                guard let req = SpotifyPlaylistRequests.makeWebAPIUpdatePlaylistRequest(
                    playlistID: request.playlistID,
                    fields: ["description": text],
                    token: creds.accessToken,
                    clientToken: creds.clientToken,
                    userAgent: config.userAgent
                ) else {
                    throw PluginError(code: .internal, message: "Failed to construct Spotify description request.")
                }
                let resp = try await client.send(req)
                try await client.handleWriteErrors(response: resp, operation: "editing playlist descriptions")
                guard (200..<300).contains(resp.statusCode) else {
                    throw PluginError(code: .network, message: "Spotify playlist description returned HTTP \(resp.statusCode).")
                }
            }
        )
    }

    /// Creates a new Spotify playlist and registers it at the top of the user's library rootlist.
    /// Resolves the canonical username beforehand so any expired token fails before creating an upstream playlist.
    func createPlaylist(request: PlaylistCreateRequest, config: Pathfinder.Config) async throws -> PlaylistCreateResult {
        try Task.checkCancellation()
        let trimmed = request.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw PluginError(code: .unsupported, message: "Playlist name cannot be empty.")
        }

        let creds = try await tokenManager.getUserWriteCredentials()
        let username = await account.resolveCanonicalUsername(
            accessToken: creds.accessToken,
            clientToken: creds.clientToken,
            userAgent: config.userAgent
        )

        guard let createReq = SpotifyPlaylistRequests.makeSpClientCreatePlaylistRequest(
            name: trimmed,
            description: request.description,
            token: creds.accessToken,
            clientToken: creds.clientToken,
            userAgent: config.userAgent
        ) else {
            throw PluginError(code: .internal, message: "Failed to construct Spotify create-playlist request.")
        }

        let createResp = try await client.send(createReq)
        try await client.handleWriteErrors(response: createResp, operation: "creating playlists")
        guard (200..<300).contains(createResp.statusCode),
              let createJSON = (try? JSONSerialization.jsonObject(with: createResp.body)) as? [String: Any],
              let uri = createJSON["uri"] as? String, !uri.isEmpty else {
            throw PluginError(code: .network, message: "Spotify create playlist returned HTTP \(createResp.statusCode).")
        }

        let newID = SpotifyURL.idFromURI(uri)
        guard SpotifyURL.isValidSpotifyID(newID) else {
            throw PluginError(code: .apiChanged, message: "Spotify returned an unrecognized playlist URI: \(uri)")
        }

        // Adding to rootlist is best-effort after playlist creation: never re-throw `.unauthorized` or `.network`
        // so the host retry wrapper cannot accidentally create a second duplicate playlist on Spotify.
        if let username,
           let rootReq = SpotifyPlaylistRequests.makeSpClientAddToRootlistRequest(
               username: username,
               playlistURI: uri,
               timestampMs: Int64(Date().timeIntervalSince1970 * 1000),
               token: creds.accessToken,
               clientToken: creds.clientToken,
               userAgent: config.userAgent
           ) {
            if let rootResp = try? await client.send(rootReq), !(200..<300).contains(rootResp.statusCode) {
                await client.log(.warning, "Spotify rootlist add returned HTTP \(rootResp.statusCode) for \(uri).")
            }
        } else {
            await client.log(.warning, "Could not resolve Spotify canonical username; playlist \(uri) created without rootlist link.")
        }

        let session = await tokenManager.currentUserSession()
        let ownerName = session?.displayName ?? session?.username
        let playlist = Playlist(
            source: "spotify",
            sourceID: newID,
            title: trimmed,
            owner: ownerName,
            artworkURL: nil,
            revision: SpotifyParsers.computeRevision(title: trimmed, trackIDs: [])
        )
        let webURL = URL(string: "https://open.spotify.com/playlist/\(newID)")!
        return PlaylistCreateResult(playlist: playlist, url: webURL)
    }

    func setPlaylistArtwork(request: PlaylistArtworkRequest, config: Pathfinder.Config) async throws {
        try Task.checkCancellation()
        guard !request.playlistID.isEmpty else {
            throw PluginError(code: .unsupported, message: "Missing Spotify playlist ID.")
        }

        let creds = try await tokenManager.getUserWriteCredentials()
        let op: [String: Any]
        if let jpegData = request.jpegData, !jpegData.isEmpty {
            guard let uploadReq = SpotifyPlaylistRequests.makeUploadPlaylistImageRequest(
                jpegData: jpegData,
                token: creds.accessToken,
                clientToken: creds.clientToken,
                userAgent: config.userAgent
            ) else {
                throw PluginError(code: .internal, message: "Failed to construct Spotify image upload request.")
            }
            let uploadResp = try await client.send(uploadReq)
            try await client.handleWriteErrors(response: uploadResp, operation: "uploading playlist cover")
            guard (200..<300).contains(uploadResp.statusCode),
                  let uploadJSON = (try? JSONSerialization.jsonObject(with: uploadResp.body)) as? [String: Any],
                  let uploadToken = uploadJSON["uploadToken"] as? String, !uploadToken.isEmpty else {
                throw PluginError(code: .network, message: "Spotify cover upload returned HTTP \(uploadResp.statusCode).")
            }

            guard let regReq = SpotifyPlaylistRequests.makeRegisterPlaylistImageRequest(
                playlistID: request.playlistID,
                uploadToken: uploadToken,
                token: creds.accessToken,
                clientToken: creds.clientToken,
                userAgent: config.userAgent
            ) else {
                throw PluginError(code: .internal, message: "Failed to construct Spotify register-image request.")
            }
            let regResp = try await client.send(regReq)
            try await client.handleWriteErrors(response: regResp, operation: "registering playlist cover")
            guard (200..<300).contains(regResp.statusCode),
                  let regJSON = (try? JSONSerialization.jsonObject(with: regResp.body)) as? [String: Any],
                  let picture = regJSON["picture"] as? String, !picture.isEmpty else {
                throw PluginError(code: .network, message: "Spotify register image returned HTTP \(regResp.statusCode).")
            }
            op = SpotifyPlaylistRequests.updateListAttributesOp(values: ["picture": picture])
        } else {
            op = SpotifyPlaylistRequests.updateListAttributesOp(values: [:], cleared: ["LIST_PICTURE"])
        }

        try await sendSpClientPlaylistChanges(
            requestBuilder: {
                SpotifyPlaylistRequests.makeSpClientChangesRequest(
                    playlistID: request.playlistID,
                    ops: [op],
                    token: creds.accessToken,
                    clientToken: creds.clientToken,
                    userAgent: config.userAgent
                )
            },
            operation: "updating playlist cover",
            fallback: nil
        )
    }

    // MARK: - Helpers

    private func postAddPlaylistItems(
        playlistID: String,
        uris: [String],
        accessToken: String,
        clientToken: String?,
        userAgent: String
    ) async throws {
        try await sendSpClientPlaylistChanges(
            requestBuilder: {
                SpotifyPlaylistRequests.makeSpClientAddItemsRequest(
                    playlistID: playlistID,
                    uris: uris,
                    token: accessToken,
                    clientToken: clientToken,
                    userAgent: userAgent
                )
            },
            operation: "adding tracks",
            fallback: {
                for suffix in ["items", "tracks"] {
                    guard let req = SpotifyPlaylistRequests.makeWebAPIAddItemsRequest(
                        playlistID: playlistID,
                        uris: uris,
                        pathSuffix: suffix,
                        token: accessToken,
                        clientToken: clientToken,
                        userAgent: userAgent
                    ) else {
                        throw PluginError(code: .internal, message: "Failed to construct Spotify add-tracks request.")
                    }
                    let resp = try await client.send(req)
                    try await client.handleWriteErrors(response: resp, operation: "adding tracks")
                    if (resp.statusCode == 404 || resp.statusCode == 405) && suffix == "items" {
                        continue
                    }
                    guard (200..<300).contains(resp.statusCode) else {
                        throw PluginError(code: .network, message: "Spotify add tracks returned HTTP \(resp.statusCode).")
                    }
                    return
                }
            }
        )
    }

    private func sendSpClientPlaylistChanges(
        requestBuilder: () -> URLRequest?,
        operation: String,
        fallback: (() async throws -> Void)?
    ) async throws {
        guard let spReq = requestBuilder() else {
            throw PluginError(code: .internal, message: "Failed to construct Spotify request for \(operation).")
        }
        let spResp = try await client.send(spReq)
        try await client.handleWriteErrors(response: spResp, operation: operation)
        if (200..<300).contains(spResp.statusCode) {
            if let json = (try? JSONSerialization.jsonObject(with: spResp.body)) as? [String: Any],
               let errors = json["errors"] as? [[String: Any]], !errors.isEmpty {
                let msg = errors.compactMap { $0["message"] as? String }.joined(separator: "; ")
                throw PluginError(code: .network, message: msg.isEmpty ? "Spotify rejected playlist change." : msg)
            }
            return
        }

        if let fallback, [404, 405, 415, 501].contains(spResp.statusCode) {
            try await fallback()
            return
        }
        throw PluginError(code: .network, message: "Spotify \(operation) returned HTTP \(spResp.statusCode).")
    }
}
