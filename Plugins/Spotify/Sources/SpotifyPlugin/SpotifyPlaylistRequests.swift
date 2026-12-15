import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import PluginKit

/// Spotify spclient and Web API request builders for playlists, library browsing, covers, and search.
enum SpotifyPlaylistRequests {
    static let spclientPlaylistBase = "https://spclient.wg.spotify.com/playlist/v2/playlist"
    static let spclientRootlistBase = "https://spclient.wg.spotify.com/playlist/v2/user"
    static let playlistUploadImageURL = "https://image-upload.spotify.com/v4/playlist"

    static func makeMePlaylistsURL(offset: Int = 0, limit: Int = 50) -> URL? {
        var components = URLComponents(string: "https://api.spotify.com/v1/me/playlists")
        components?.queryItems = [
            URLQueryItem(name: "limit", value: String(max(1, min(50, limit)))),
            URLQueryItem(name: "offset", value: String(max(0, offset))),
        ]
        return components?.url
    }

    static func makeMeTracksURL(offset: Int = 0, limit: Int = 50) -> URL? {
        var components = URLComponents(string: "https://api.spotify.com/v1/me/tracks")
        components?.queryItems = [
            URLQueryItem(name: "limit", value: String(max(1, min(50, limit)))),
            URLQueryItem(name: "offset", value: String(max(0, offset))),
        ]
        return components?.url
    }

    static func makeSearchTracksRequest(
        query: String,
        limit: Int = 10,
        token: String,
        clientToken: String?,
        userAgent: String
    ) -> URLRequest? {
        guard var components = URLComponents(string: "https://api.spotify.com/v1/search") else { return nil }
        components.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "type", value: "track"),
            URLQueryItem(name: "limit", value: String(min(max(limit, 1), 20))),
        ]
        guard let url = components.url else { return nil }
        return SpotifyClient.authorizedRequest(url: url, token: token, clientToken: clientToken, userAgent: userAgent)
    }

    static func makeWebAPIPutRequest(
        playlistID: String,
        pathSuffix: String = "tracks",
        token: String,
        clientToken: String?,
        userAgent: String,
        rangeStart: Int,
        rangeLength: Int,
        insertBefore: Int
    ) -> URLRequest? {
        guard let url = URL(string: "https://api.spotify.com/v1/playlists/\(playlistID)/\(pathSuffix)") else { return nil }
        let payload: [String: Any] = [
            "range_start": rangeStart,
            "range_length": rangeLength,
            "insert_before": insertBefore,
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) else { return nil }
        return SpotifyClient.authorizedRequest(
            url: url,
            token: token,
            clientToken: clientToken,
            userAgent: userAgent,
            method: "PUT",
            contentType: "application/json",
            body: body
        )
    }

    static func makeSpClientMoveItemsRequest(
        playlistID: String,
        rangeStart: Int,
        rangeLength: Int,
        insertBefore: Int,
        token: String,
        clientToken: String?,
        userAgent: String
    ) -> URLRequest? {
        let op: [String: Any] = [
            "kind": "MOV",
            "mov": [
                "fromIndex": rangeStart,
                "length": rangeLength,
                "toIndex": insertBefore,
            ],
        ]
        return makeSpClientChangesRequest(
            playlistID: playlistID,
            ops: [op],
            token: token,
            clientToken: clientToken,
            userAgent: userAgent
        )
    }

    static func makeWebAPIAddItemsRequest(
        playlistID: String,
        uris: [String],
        pathSuffix: String = "items",
        token: String,
        clientToken: String?,
        userAgent: String
    ) -> URLRequest? {
        guard let url = URL(string: "https://api.spotify.com/v1/playlists/\(playlistID)/\(pathSuffix)") else { return nil }
        let payload: [String: Any] = ["uris": uris]
        guard let body = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) else { return nil }
        return SpotifyClient.authorizedRequest(
            url: url,
            token: token,
            clientToken: clientToken,
            userAgent: userAgent,
            method: "POST",
            contentType: "application/json",
            body: body
        )
    }

    static func makeWebAPIUpdatePlaylistRequest(
        playlistID: String,
        name: String,
        token: String,
        clientToken: String?,
        userAgent: String
    ) -> URLRequest? {
        makeWebAPIUpdatePlaylistRequest(
            playlistID: playlistID,
            fields: ["name": name],
            token: token,
            clientToken: clientToken,
            userAgent: userAgent
        )
    }

    /// `PUT /v1/playlists/{id}` with the given details (name, description).
    static func makeWebAPIUpdatePlaylistRequest(
        playlistID: String,
        fields: [String: String],
        token: String,
        clientToken: String?,
        userAgent: String
    ) -> URLRequest? {
        guard let url = URL(string: "https://api.spotify.com/v1/playlists/\(playlistID)") else { return nil }
        let payload: [String: Any] = fields
        guard let body = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) else { return nil }
        return SpotifyClient.authorizedRequest(
            url: url,
            token: token,
            clientToken: clientToken,
            userAgent: userAgent,
            method: "PUT",
            contentType: "application/json",
            body: body
        )
    }

    static func makeSpClientChangesRequest(
        playlistID: String,
        ops: [[String: Any]],
        token: String,
        clientToken: String?,
        userAgent: String
    ) -> URLRequest? {
        guard let url = URL(string: "\(spclientPlaylistBase)/\(playlistID)/changes") else { return nil }
        return makeSpClientDeltaPostRequest(
            url: url,
            ops: ops,
            wantSyncResult: true,
            token: token,
            clientToken: clientToken,
            userAgent: userAgent
        )
    }

    private static func makeSpClientDeltaPostRequest(
        url: URL,
        ops: [[String: Any]],
        wantSyncResult: Bool,
        token: String,
        clientToken: String?,
        userAgent: String
    ) -> URLRequest? {
        var payload: [String: Any] = [
            "deltas": [
                [
                    "ops": ops,
                    "info": [
                        "source": [
                            "client": "WEBPLAYER",
                        ]
                    ],
                ]
            ],
        ]
        if wantSyncResult {
            payload["wantSyncResult"] = true
        }
        guard let body = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) else { return nil }
        return SpotifyClient.authorizedRequest(
            url: url,
            token: token,
            clientToken: clientToken,
            userAgent: userAgent,
            method: "POST",
            contentType: "application/json;charset=UTF-8",
            body: body
        )
    }

    static func makeSpClientRenamePlaylistRequest(
        playlistID: String,
        name: String,
        token: String,
        clientToken: String?,
        userAgent: String
    ) -> URLRequest? {
        makeSpClientChangesRequest(
            playlistID: playlistID,
            ops: [updateListAttributesOp(values: ["name": name])],
            token: token,
            clientToken: clientToken,
            userAgent: userAgent
        )
    }

    static func updateListAttributesOp(values: [String: Any], cleared: [String] = []) -> [String: Any] {
        var fullValues: [String: Any] = [
            "formatAttributes": [Any](),
            "pictureSize": [Any](),
        ]
        for (k, v) in values {
            fullValues[k] = v
        }
        return [
            "kind": "UPDATE_LIST_ATTRIBUTES",
            "updateListAttributes": [
                "newAttributes": [
                    "values": fullValues,
                    "noValue": cleared,
                ]
            ],
        ]
    }

    static func makeSpClientAddItemsRequest(
        playlistID: String,
        uris: [String],
        token: String,
        clientToken: String?,
        userAgent: String
    ) -> URLRequest? {
        let items: [[String: Any]] = uris.map { ["uri": $0, "attributes": [String: Any]()] }
        let op: [String: Any] = [
            "kind": "ADD",
            "add": [
                "items": items,
                "addLast": true,
            ],
        ]
        return makeSpClientChangesRequest(playlistID: playlistID, ops: [op], token: token, clientToken: clientToken, userAgent: userAgent)
    }

    static func makeSpClientRemoveItemsRequest(
        playlistID: String,
        uris: [String],
        token: String,
        clientToken: String?,
        userAgent: String
    ) -> URLRequest? {
        let items: [[String: Any]] = uris.map { ["uri": $0] }
        let op: [String: Any] = [
            "kind": "REM",
            "rem": [
                "items": items,
                "itemsAsKey": true,
            ],
        ]
        return makeSpClientChangesRequest(playlistID: playlistID, ops: [op], token: token, clientToken: clientToken, userAgent: userAgent)
    }

    static func makeWebAPIRemoveItemsRequest(
        playlistID: String,
        uris: [String],
        token: String,
        clientToken: String?,
        userAgent: String
    ) -> URLRequest? {
        guard let url = URL(string: "https://api.spotify.com/v1/playlists/\(playlistID)/tracks") else { return nil }
        let tracks: [[String: Any]] = uris.map { ["uri": $0] }
        let payload: [String: Any] = ["tracks": tracks]
        guard let body = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) else { return nil }
        return SpotifyClient.authorizedRequest(
            url: url,
            token: token,
            clientToken: clientToken,
            userAgent: userAgent,
            method: "DELETE",
            contentType: "application/json",
            body: body
        )
    }

    static func makeSpClientCreatePlaylistRequest(
        name: String,
        description: String?,
        token: String,
        clientToken: String?,
        userAgent: String
    ) -> URLRequest? {
        guard let url = URL(string: spclientPlaylistBase) else { return nil }
        var values: [String: Any] = ["name": name]
        if let description, !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            values["description"] = description.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let payload: [String: Any] = [
            "ops": [updateListAttributesOp(values: values)]
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) else { return nil }
        return SpotifyClient.authorizedRequest(
            url: url,
            token: token,
            clientToken: clientToken,
            userAgent: userAgent,
            method: "POST",
            contentType: "application/json;charset=UTF-8",
            body: body
        )
    }

    static func makeSpClientAddToRootlistRequest(
        username: String,
        playlistURI: String,
        timestampMs: Int64,
        token: String,
        clientToken: String?,
        userAgent: String
    ) -> URLRequest? {
        let encodedUser = username.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? username
        guard let url = URL(string: "\(spclientRootlistBase)/\(encodedUser)/rootlist/changes") else { return nil }
        let op: [String: Any] = [
            "kind": "ADD",
            "add": [
                "items": [
                    [
                        "uri": playlistURI,
                        "attributes": [
                            "timestamp": String(timestampMs),
                        ],
                    ]
                ],
                "addFirst": true,
            ],
        ]
        return makeSpClientDeltaPostRequest(url: url, ops: [op], wantSyncResult: false, token: token, clientToken: clientToken, userAgent: userAgent)
    }

    static func makeUploadPlaylistImageRequest(
        jpegData: Data,
        token: String,
        clientToken: String?,
        userAgent: String
    ) -> URLRequest? {
        guard let url = URL(string: playlistUploadImageURL) else { return nil }
        return SpotifyClient.authorizedRequest(
            url: url,
            token: token,
            clientToken: clientToken,
            userAgent: userAgent,
            method: "POST",
            contentType: "image/jpeg",
            body: jpegData
        )
    }

    static func makeRegisterPlaylistImageRequest(
        playlistID: String,
        uploadToken: String,
        token: String,
        clientToken: String?,
        userAgent: String
    ) -> URLRequest? {
        guard let url = URL(string: "\(spclientPlaylistBase)/\(playlistID)/register-image") else { return nil }
        let payload: [String: Any] = ["uploadToken": uploadToken]
        guard let body = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) else { return nil }
        return SpotifyClient.authorizedRequest(
            url: url,
            token: token,
            clientToken: clientToken,
            userAgent: userAgent,
            method: "POST",
            contentType: "application/json;charset=UTF-8",
            body: body
        )
    }
}
