import Foundation
import PluginKit

/// Authenticated YouTube Music playlist creation, reordering, track search/matching, and artwork uploads.
struct YTMusicPlaylistEditor: Sendable {
    private let client: InnerTubeClient
    private let reader: YTMusicBrowseReader

    init(client: InnerTubeClient, reader: YTMusicBrowseReader) {
        self.client = client
        self.reader = reader
    }

    func reorder(request: PlaylistReorderRequest) async throws {
        try Task.checkCancellation()
        let cleanID = YouTubeMusicURL.stripVLPrefix(request.playlistID)
        guard !cleanID.isEmpty else {
            throw PluginError(code: .unsupported, message: "Missing YouTube Music playlist ID.")
        }

        let session = try await client.requireSession()
        var clientCfg = try await client.clientConfig()

        // InnerTube ACTION_MOVE_VIDEO_BEFORE needs exact `setVideoId`s and (when not moving to end) the successor `setVideoId`.
        let needsFetchForUIDs = request.movedItemUIDs.isEmpty
            || (request.beforeItemUID == nil && !request.atEnd)
        let fetched: PlaylistFetchResult? = needsFetchForUIDs
            ? (try? await reader.fetchPlaylist(url: URL(string: "https://music.youtube.com/playlist?list=\(cleanID)")!))
            : nil
        let fetchedUIDs = fetched?.tracks.compactMap(\.remoteItemUID) ?? []

        var movedUIDs = request.movedItemUIDs
        if movedUIDs.isEmpty, let tracks = fetched?.tracks,
           request.rangeStart >= 0,
           request.rangeStart + request.rangeLength <= tracks.count {
            movedUIDs = Array(tracks[request.rangeStart..<(request.rangeStart + request.rangeLength)]).compactMap(\.remoteItemUID)
        }
        guard !movedUIDs.isEmpty else {
            throw PluginError(code: .unsupported, message: "Could not resolve playlist item IDs to reorder on YouTube Music.")
        }

        let movedSet = Set(movedUIDs)
        var successorUID: String? = request.beforeItemUID
        if successorUID == nil && request.atStart {
            successorUID = fetchedUIDs.first(where: { !movedSet.contains($0) })
        } else if request.atEnd {
            successorUID = nil
        }

        let actions: [[String: Any]] = movedUIDs.map { uid in
            var act: [String: Any] = [
                "action": "ACTION_MOVE_VIDEO_BEFORE",
                "setVideoId": uid,
            ]
            if let successorUID, !successorUID.isEmpty {
                act["movedSetVideoIdSuccessor"] = successorUID
            }
            return act
        }

        try await sendEditPlaylist(
            playlistID: cleanID,
            actions: actions,
            clientConfig: &clientCfg,
            session: session,
            failureMessage: "Order changed manually (local only). Only playlists that you own can be modified on YouTube Music."
        )
    }

    /// Searches YouTube Music for each input track in bounded parallel workers and appends via `ACTION_ADD_VIDEO`.
    func addTracks(request: PlaylistAddTracksRequest) async throws -> PlaylistAddTracksResult {
        try Task.checkCancellation()
        let cleanID = YouTubeMusicURL.stripVLPrefix(request.playlistID)
        guard !cleanID.isEmpty else {
            throw PluginError(code: .unsupported, message: "Missing YouTube Music playlist ID.")
        }
        guard !request.tracks.isEmpty else {
            return PlaylistAddTracksResult(added: [], notFoundTitles: [])
        }

        let session = try await client.requireSession()
        var clientCfg = try await client.clientConfig()

        let tracks = request.tracks
        let maxWorkers = min(min(4, max(1, ProcessInfo.processInfo.activeProcessorCount)), tracks.count)
        var matchesByIndex = [TrackRef?](repeating: nil, count: tracks.count)

        let cfgSnapshot = clientCfg
        try await withThrowingTaskGroup(of: (Int, TrackRef?).self) { group in
            var nextIndex = 0
            func enqueueNext() {
                let idx = nextIndex
                nextIndex += 1
                let input = tracks[idx]
                group.addTask {
                    let match = try await searchBestTrack(input: input, clientConfig: cfgSnapshot, session: session)
                    return (idx, match)
                }
            }
            for _ in 0..<maxWorkers {
                enqueueNext()
            }
            for try await (idx, match) in group {
                matchesByIndex[idx] = match
                if nextIndex < tracks.count {
                    enqueueNext()
                }
            }
        }

        var added: [PlaylistAddedTrackResult] = []
        var actions: [[String: Any]] = []
        var notFound: [String] = []
        for (index, input) in tracks.enumerated() {
            if let match = matchesByIndex[index], !match.sourceID.isEmpty {
                added.append(PlaylistAddedTrackResult(index: index, matchedTrack: match))
                actions.append([
                    "action": "ACTION_ADD_VIDEO",
                    "addedVideoId": match.sourceID,
                ])
            } else {
                notFound.append(input.title)
            }
        }

        guard !actions.isEmpty else {
            throw PluginError(code: .notFound, message: "Could not find matching tracks on YouTube Music.")
        }

        var cursor = 0
        var assignedSetIDs: [String] = []
        while cursor < actions.count {
            let chunk = Array(actions[cursor..<min(cursor + 50, actions.count)])
            cursor += chunk.count
            let respJSON = try await sendEditPlaylist(
                playlistID: cleanID,
                actions: chunk,
                clientConfig: &clientCfg,
                session: session,
                failureMessage: "Only playlists that you own can be modified on YouTube Music."
            )
            if let results = respJSON["playlistEditResults"] as? [[String: Any]] {
                for r in results {
                    if let addedData = r["playlistEditVideoAddedResultData"] as? [String: Any],
                       let setID = addedData["setVideoId"] as? String {
                        assignedSetIDs.append(setID)
                    }
                }
            }
        }

        if assignedSetIDs.count == added.count {
            for i in added.indices {
                added[i].matchedTrack.remoteItemUID = assignedSetIDs[i]
            }
        }

        return PlaylistAddTracksResult(added: added, notFoundTitles: notFound)
    }

    func removeTracks(request: PlaylistRemoveTracksRequest) async throws {
        try Task.checkCancellation()
        let cleanID = YouTubeMusicURL.stripVLPrefix(request.playlistID)
        guard !cleanID.isEmpty else {
            throw PluginError(code: .unsupported, message: "Missing YouTube Music playlist ID.")
        }

        let cleanIDs = request.trackIDs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !cleanIDs.isEmpty else { return }

        let session = try await client.requireSession()
        var clientCfg = try await client.clientConfig()

        let pairs = try await resolveRemovalPairs(cleanID: cleanID, trackIDs: cleanIDs, itemUIDs: request.itemUIDs)
        guard !pairs.isEmpty else {
            throw PluginError(code: .notFound, message: "Could not match tracks to remove from YouTube Music playlist.")
        }

        var cursor = 0
        while cursor < pairs.count {
            let chunk = Array(pairs[cursor..<min(cursor + 50, pairs.count)])
            cursor += chunk.count
            let actions: [[String: Any]] = chunk.map { pair in
                [
                    "action": "ACTION_REMOVE_VIDEO",
                    "removedVideoId": pair.videoID,
                    "setVideoId": pair.setVideoID,
                ]
            }
            try await sendEditPlaylist(
                playlistID: cleanID,
                actions: actions,
                clientConfig: &clientCfg,
                session: session,
                failureMessage: "Only playlists that you own can be modified on YouTube Music."
            )
        }
    }

    func renamePlaylist(request: PlaylistRenameRequest) async throws {
        try Task.checkCancellation()
        let cleanID = YouTubeMusicURL.stripVLPrefix(request.playlistID)
        let trimmed = request.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanID.isEmpty, !trimmed.isEmpty else {
            throw PluginError(code: .unsupported, message: "Playlist name cannot be empty.")
        }

        let session = try await client.requireSession()
        var clientCfg = try await client.clientConfig()

        try await sendEditPlaylist(
            playlistID: cleanID,
            actions: [[
                "action": "ACTION_SET_PLAYLIST_NAME",
                "playlistName": trimmed,
            ]],
            clientConfig: &clientCfg,
            session: session,
            failureMessage: "Only playlists that you own can be renamed on YouTube Music."
        )
    }

    func setPlaylistDescription(request: PlaylistDescriptionRequest) async throws {
        try Task.checkCancellation()
        let cleanID = YouTubeMusicURL.stripVLPrefix(request.playlistID)
        guard !cleanID.isEmpty else { throw PluginError(code: .unsupported, message: "Unknown playlist.") }
        let session = try await client.requireSession()
        var clientCfg = try await client.clientConfig()
        try await sendEditPlaylist(
            playlistID: cleanID,
            actions: [[
                "action": "ACTION_SET_PLAYLIST_DESCRIPTION",
                "playlistDescription": request.description.trimmingCharacters(in: .whitespacesAndNewlines),
            ]],
            clientConfig: &clientCfg,
            session: session,
            failureMessage: "Only playlists that you own can be edited on YouTube Music."
        )
    }

    func createPlaylist(request: PlaylistCreateRequest) async throws -> PlaylistCreateResult {
        try Task.checkCancellation()
        let trimmed = request.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw PluginError(code: .unsupported, message: "Playlist name cannot be empty.")
        }

        let session = try await client.requireSession()
        let clientCfg = try await client.clientConfig()

        var payload: [String: Any] = [
            "title": trimmed,
            "privacyStatus": "PRIVATE",
        ]
        if let desc = request.description?.trimmingCharacters(in: .whitespacesAndNewlines), !desc.isEmpty {
            payload["description"] = desc
        }

        let resp = try await client.postAPI(
            endpoint: "playlist/create",
            payload: payload,
            clientConfig: clientCfg,
            session: session,
            allowAnonymousRetryOnConfig: false
        )

        guard let json = (try? JSONSerialization.jsonObject(with: resp.data)) as? [String: Any],
              let playlistID = json["playlistId"] as? String, !playlistID.isEmpty else {
            throw PluginError(code: .apiChanged, message: "YouTube Music did not return a created playlist ID.")
        }

        let cleanID = YouTubeMusicURL.stripVLPrefix(playlistID)
        let playlist = Playlist(
            source: "youtube-music",
            sourceID: cleanID,
            title: trimmed,
            owner: session.displayName,
            artworkURL: nil,
            revision: YTMusicBrowseParser.computeRevision(title: trimmed, trackIDs: [])
        )
        let webURL = URL(string: "https://music.youtube.com/playlist?list=\(cleanID)")!
        return PlaylistCreateResult(playlist: playlist, url: webURL)
    }

    func setPlaylistArtwork(request: PlaylistArtworkRequest) async throws {
        try Task.checkCancellation()
        let cleanID = YouTubeMusicURL.stripVLPrefix(request.playlistID)
        guard !cleanID.isEmpty else {
            throw PluginError(code: .unsupported, message: "Missing YouTube Music playlist ID.")
        }
        guard let jpegData = request.jpegData, !jpegData.isEmpty else {
            throw PluginError(code: .unsupported, message: "YouTube Music requires an image to update playlist cover art.")
        }

        let session = try await client.requireSession()
        var clientCfg = try await client.clientConfig()
        let blobID = try await client.uploadCustomThumbnail(jpegData: jpegData, clientConfig: clientCfg, session: session)

        try await sendEditPlaylist(
            playlistID: cleanID,
            actions: [[
                "action": "ACTION_SET_CUSTOM_THUMBNAIL",
                "addedCustomThumbnail": [
                    "playlistScottyEncryptedBlobId": blobID,
                ],
            ]],
            clientConfig: &clientCfg,
            session: session,
            failureMessage: "Only playlists that you own on a phone-verified YouTube account can use custom covers (youtube.com/verify)."
        )
    }

    // MARK: - Helpers

    private func resolveRemovalPairs(
        cleanID: String,
        trackIDs: [String],
        itemUIDs: [String]
    ) async throws -> [(videoID: String, setVideoID: String)] {
        if itemUIDs.count == trackIDs.count && !itemUIDs.contains(where: { $0.isEmpty }) {
            return Array(zip(trackIDs, itemUIDs)).map { ($0.0, $0.1) }
        }
        // Resolve missing `setVideoId`s on demand via a browse call.
        let fetched = try await reader.fetchPlaylist(url: URL(string: "https://music.youtube.com/playlist?list=\(cleanID)")!)
        var availableByVideo: [String: [String]] = [:]
        for t in fetched.tracks {
            if let uid = t.remoteItemUID, !uid.isEmpty {
                availableByVideo[t.sourceID, default: []].append(uid)
            }
        }
        var pairs: [(videoID: String, setVideoID: String)] = []
        for (idx, vid) in trackIDs.enumerated() {
            if idx < itemUIDs.count, !itemUIDs[idx].isEmpty {
                pairs.append((vid, itemUIDs[idx]))
            } else if var queue = availableByVideo[vid], !queue.isEmpty {
                let uid = queue.removeFirst()
                availableByVideo[vid] = queue
                pairs.append((vid, uid))
            }
        }
        return pairs
    }

    private func searchBestTrack(
        input: PlaylistAddTrackInput,
        clientConfig: InnerTubeClientConfig,
        session: YTMusicUserSession
    ) async throws -> TrackRef? {
        try Task.checkCancellation()
        var cfg = clientConfig
        let rawQuery = [input.title, input.artist]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !rawQuery.isEmpty else { return nil }

        // First search filtered to YouTube Music Songs; fall back to unfiltered search if needed.
        for params in [InnerTube.songsSearchParams, nil] as [String?] {
            var payload: [String: Any] = ["query": rawQuery]
            if let params { payload["params"] = params }
            let resp = try await client.postAPI(
                endpoint: "search",
                payload: payload,
                clientConfig: cfg,
                session: session,
                allowAnonymousRetryOnConfig: true
            )
            cfg = resp.clientConfig
            let candidates = (try? YTMusicTrackParser.parseSearchTracks(data: resp.data)) ?? []
            if let best = YTMusicTrackParser.selectBestMatch(candidates: candidates, input: input) {
                return best
            }
        }
        return nil
    }

    @discardableResult
    private func sendEditPlaylist(
        playlistID: String,
        actions: [[String: Any]],
        clientConfig: inout InnerTubeClientConfig,
        session: YTMusicUserSession,
        failureMessage: String
    ) async throws -> [String: Any] {
        let resp = try await client.postAPI(
            endpoint: "browse/edit_playlist",
            payload: [
                "playlistId": playlistID,
                "actions": actions,
            ],
            clientConfig: clientConfig,
            session: session,
            allowAnonymousRetryOnConfig: false
        )
        clientConfig = resp.clientConfig
        guard let json = (try? JSONSerialization.jsonObject(with: resp.data)) as? [String: Any] else {
            throw PluginError(code: .apiChanged, message: "YouTube Music edit_playlist returned invalid JSON.")
        }
        if let status = json["status"] as? String,
           status.localizedCaseInsensitiveContains("FAILED") {
            throw PluginError(code: .unsupported, message: failureMessage)
        }
        return json
    }
}
