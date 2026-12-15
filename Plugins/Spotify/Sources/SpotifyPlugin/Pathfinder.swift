import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import PluginKit

/// Spotify Pathfinder persisted GraphQL operations and response classification (`SPO-4`, `SPO-8`).
public enum Pathfinder {
    public static let endpoint = "https://api-partner.spotify.com/pathfinder/v1/query"
    public static let mutationEndpointV2 = "https://api-partner.spotify.com/pathfinder/v2/query"
    public static let playlistPageLimit = 100
    public static let albumPageLimit = 50
    public static let maxPages = 100

    public struct Config: Sendable, Equatable {
        public var fetchPlaylistHash: String
        public var getAlbumHash: String
        public var moveItemsInPlaylistHash: String
        public var removeItemsFromPlaylistHash: String
        public var searchDesktopHash: String
        public var userAgent: String

        public init(
            fetchPlaylistHash: String = "a65e12194ed5fc443a1cdebed5fabe33ca5b07b987185d63c72483867ad13cb4",
            getAlbumHash: String = "b9bfabef66ed756e5e13f68a942deb60bd4125ec1f1be8cc42769dc0259b4b10",
            moveItemsInPlaylistHash: String = "b907ad6b088d5bf7680fa81198996d58398c2d55dfcdf59fcc959e0be98a418a",
            removeItemsFromPlaylistHash: String = "",
            searchDesktopHash: String = "db61238974d27839a136c9dc02bfdbe3fab7635f21cf85976ebff9a1ee281345",
            userAgent: String = TokenManager.defaultUserAgent
        ) {
            self.fetchPlaylistHash = fetchPlaylistHash
            self.getAlbumHash = getAlbumHash
            self.moveItemsInPlaylistHash = moveItemsInPlaylistHash
            self.removeItemsFromPlaylistHash = removeItemsFromPlaylistHash
            self.searchDesktopHash = searchDesktopHash
            self.userAgent = userAgent
        }

        public static func from(initializeConfig: [String: JSONValue]) -> Config {
            var cfg = Config()
            if let ua = initializeConfig["userAgent"]?.stringValue, !ua.isEmpty {
                cfg.userAgent = ua
            }
            if let pf = initializeConfig["pathfinder"]?.objectValue {
                if let plHash = pf["fetchPlaylist"]?.objectValue?["sha256"]?.stringValue, !plHash.isEmpty {
                    cfg.fetchPlaylistHash = plHash
                }
                if let alHash = pf["getAlbum"]?.objectValue?["sha256"]?.stringValue, !alHash.isEmpty {
                    cfg.getAlbumHash = alHash
                }
                if let mvHash = pf["moveItemsInPlaylist"]?.objectValue?["sha256"]?.stringValue, !mvHash.isEmpty {
                    cfg.moveItemsInPlaylistHash = mvHash
                }
                if let rmHash = pf["removeItemsFromPlaylist"]?.objectValue?["sha256"]?.stringValue, !rmHash.isEmpty {
                    cfg.removeItemsFromPlaylistHash = rmHash
                }
                if let sdHash = pf["searchDesktop"]?.objectValue?["sha256"]?.stringValue, !sdHash.isEmpty {
                    cfg.searchDesktopHash = sdHash
                }
            }
            return cfg
        }
    }

    public static func buildPlaylistRequestURL(
        playlistID: String,
        offset: Int = 0,
        limit: Int = playlistPageLimit,
        sha256Hash: String
    ) -> URL? {
        let variables: [String: Any] = [
            "uri": "spotify:playlist:\(playlistID)",
            "offset": offset,
            "limit": limit,
            "enableWatchFeedEntrypoint": false,
        ]
        return buildQueryURL(operationName: "fetchPlaylist", variables: variables, sha256Hash: sha256Hash)
    }

    public static func buildAlbumRequestURL(
        albumID: String,
        offset: Int = 0,
        limit: Int = albumPageLimit,
        sha256Hash: String
    ) -> URL? {
        let variables: [String: Any] = [
            "uri": "spotify:album:\(albumID)",
            "locale": "",
            "offset": offset,
            "limit": limit,
        ]
        return buildQueryURL(operationName: "getAlbum", variables: variables, sha256Hash: sha256Hash)
    }

    public static func buildLibraryV3URL(
        offset: Int = 0,
        limit: Int = 50,
        sha256Hash: String,
        endpointBase: String = endpoint
    ) -> URL? {
        let variables: [String: Any] = [
            "filters": ["Playlists"],
            "order": NSNull(),
            "textFilter": "",
            "features": ["LIKED_SONGS", "YOUR_EPISODES"],
            "limit": max(1, min(100, limit)),
            "offset": max(0, offset),
            "flatten": true,
            "expandedFolders": [String](),
            "folderUri": NSNull(),
            "includeFoldersWhenFlattening": false,
        ]
        return buildQueryURL(operationName: "libraryV3", variables: variables, sha256Hash: sha256Hash, endpointBase: endpointBase)
    }

    public static func buildFetchLibraryTracksURL(
        offset: Int = 0,
        limit: Int = 50,
        sha256Hash: String,
        endpointBase: String = endpoint
    ) -> URL? {
        let variables: [String: Any] = [
            "offset": max(0, offset),
            "limit": max(1, min(100, limit)),
        ]
        return buildQueryURL(operationName: "fetchLibraryTracks", variables: variables, sha256Hash: sha256Hash, endpointBase: endpointBase)
    }

    public static func buildSearchDesktopBody(
        query: String,
        limit: Int = 10,
        sha256Hash: String
    ) -> Data? {
        let payload: [String: Any] = [
            "operationName": "searchDesktop",
            "variables": [
                "searchTerm": query,
                "offset": 0,
                "limit": min(max(limit, 1), 20),
                "numberOfTopResults": 5,
                "includeAudiobooks": false,
                "includeArtistHasConcertsField": false,
                "includePreReleases": false,
                "includeAlbumPreReleases": false,
                "includeAuthors": false,
                "includeEpisodeContentRatingsV2": false,
            ],
            "extensions": [
                "persistedQuery": [
                    "version": 1,
                    "sha256Hash": sha256Hash,
                ]
            ],
        ]
        return try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
    }

    public static func buildRemoveItemsBody(
        playlistID: String,
        uids: [String],
        sha256Hash: String
    ) -> Data? {
        buildPersistedMutationBody(
            operationName: "removeItemsFromPlaylist",
            variables: [
                "playlistUri": "spotify:playlist:\(playlistID)",
                "uids": uids,
            ],
            sha256Hash: sha256Hash
        )
    }

    public static func buildPersistedMutationBody(
        operationName: String,
        variables: [String: Any],
        sha256Hash: String
    ) -> Data? {
        let payload: [String: Any] = [
            "operationName": operationName,
            "variables": variables,
            "extensions": [
                "persistedQuery": [
                    "version": 1,
                    "sha256Hash": sha256Hash,
                ]
            ],
        ]
        return try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
    }

    /// Encodes a GraphQL persisted mutation body for `moveItemsInPlaylist`.
    public static func buildMoveItemsBody(
        request: PlaylistReorderRequest,
        sha256Hash: String
    ) -> Data? {
        let newPosition: [String: Any]
        if request.atStart {
            newPosition = ["moveType": "TOP_OF_PLAYLIST", "fromUid": NSNull()]
        } else if let beforeUID = request.beforeItemUID, !beforeUID.isEmpty {
            newPosition = ["moveType": "BEFORE_UID", "fromUid": beforeUID]
        } else if let afterUID = request.afterItemUID, !afterUID.isEmpty {
            newPosition = ["moveType": "AFTER_UID", "fromUid": afterUID]
        } else {
            newPosition = ["moveType": "BOTTOM_OF_PLAYLIST", "fromUid": NSNull()]
        }

        let payload: [String: Any] = [
            "operationName": "moveItemsInPlaylist",
            "variables": [
                "playlistUri": "spotify:playlist:\(request.playlistID)",
                "uids": request.movedItemUIDs,
                "newPosition": newPosition,
            ],
            "extensions": [
                "persistedQuery": [
                    "version": 1,
                    "sha256Hash": sha256Hash,
                ]
            ],
        ]
        return try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
    }

    public static func isPersistedQueryNotFound(_ body: Data) -> Bool {
        guard let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let errors = json["errors"] as? [[String: Any]] else { return false }
        return errors.contains { ($0["message"] as? String) == "PersistedQueryNotFound" }
    }

    public enum ResponseClassification {
        case success([String: Any])
        case unauthorized
        case rateLimited(retryAfterSeconds: Int)
        case error(PluginError, isAPIChanged: Bool, logDetail: String)
    }

    /// Classifies an HTTP response from Pathfinder (`status == 401`, `429`, `PersistedQueryNotFound`,
    /// missing `data`, null union `notFound`).
    public static func classifyResponse(_ response: HTTPResponseData) -> ResponseClassification {
        if response.statusCode == 401 {
            return .unauthorized
        }

        if response.statusCode == 429 {
            let raw = response.headerValue("Retry-After").flatMap { Int($0.trimmingCharacters(in: .whitespaces)) } ?? 5
            let clamped = min(max(raw, 1), 30)
            return .rateLimited(retryAfterSeconds: clamped)
        }

        if response.statusCode == 404 {
            return .error(
                PluginError(code: .notFound, message: "Spotify playlist or album not found or private."),
                isAPIChanged: false,
                logDetail: "Pathfinder returned HTTP 404"
            )
        }

        if response.statusCode >= 500 || (response.statusCode >= 400 && response.body.isEmpty) {
            return .error(
                PluginError(code: .network, message: "Spotify returned HTTP \(response.statusCode)."),
                isAPIChanged: false,
                logDetail: "Pathfinder HTTP \(response.statusCode)"
            )
        }

        guard let json = (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any] else {
            return .error(
                PluginError(code: .apiChanged, message: SpotifyMessages.apiChanged),
                isAPIChanged: true,
                logDetail: "Pathfinder returned non-JSON body (HTTP \(response.statusCode))"
            )
        }

        if let errors = json["errors"] as? [[String: Any]] {
            if errors.contains(where: { ($0["message"] as? String) == "PersistedQueryNotFound" }) {
                return .error(
                    PluginError(code: .apiChanged, message: SpotifyMessages.apiChanged),
                    isAPIChanged: true,
                    logDetail: "Pathfinder reported PersistedQueryNotFound (hash rotated)"
                )
            }
        }

        guard let data = json["data"] as? [String: Any] else {
            return .error(
                PluginError(code: .apiChanged, message: SpotifyMessages.apiChanged),
                isAPIChanged: true,
                logDetail: "Pathfinder response missing 'data' object (HTTP \(response.statusCode))"
            )
        }

        let allNull = !data.isEmpty && data.values.allSatisfy { $0 is NSNull }
        if allNull {
            return .error(
                PluginError(code: .notFound, message: "Spotify playlist or album was deleted or is private."),
                isAPIChanged: false,
                logDetail: "Pathfinder returned null entity union"
            )
        }

        return .success(data)
    }

    // MARK: - Query Serialization

    private static func buildQueryURL(
        operationName: String,
        variables: [String: Any],
        sha256Hash: String,
        endpointBase: String = endpoint
    ) -> URL? {
        let extensions: [String: Any] = [
            "persistedQuery": [
                "version": 1,
                "sha256Hash": sha256Hash,
            ]
        ]

        guard let varsData = try? JSONSerialization.data(withJSONObject: variables, options: [.sortedKeys]),
              let extData = try? JSONSerialization.data(withJSONObject: extensions, options: [.sortedKeys]),
              let varsStr = String(data: varsData, encoding: .utf8),
              let extStr = String(data: extData, encoding: .utf8),
              var components = URLComponents(string: endpointBase) else {
            return nil
        }

        components.queryItems = [
            URLQueryItem(name: "operationName", value: operationName),
            URLQueryItem(name: "variables", value: varsStr),
            URLQueryItem(name: "extensions", value: extStr),
        ]
        return components.url
    }
}
