import Foundation
import PluginKit

/// Parsed InnerTube playlist or album page result.
public struct ParsedBrowsePage: Sendable {
    public var title: String
    public var owner: String?
    public var artworkURL: URL?
    public var releaseDate: String?
    public var albumArtist: String?
    public var tracks: [TrackRef]
    public var continuationToken: String?
    public var description: String? = nil
}

/// Parses YouTube Music playlist/album browse pages, continuations, HTML fallbacks, and account menus.
public enum YTMusicBrowseParser {
    public struct ParsedHeaderInfo: Sendable {
        public var title: String?
        public var owner: String?
        public var artworkURL: URL?
        public var releaseDate: String?
        public var albumArtist: String?
    }

    public static func parseBrowseInitial(
        data: Data,
        target: YouTubeMusicTarget
    ) throws -> ParsedBrowsePage {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw PluginError(code: .apiChanged, message: "YouTube Music browse response is not valid JSON.")
        }

        if let errorObj = root["error"] as? [String: Any] {
            let code = errorObj["code"] as? Int ?? 0
            let msg = errorObj["message"] as? String ?? "YouTube Music returned an error."
            if code == 404 {
                throw PluginError(code: .notFound, message: "This playlist doesn't exist or is private.")
            }
            if code == 401 || code == 403 {
                throw PluginError(code: .unauthorized, message: msg)
            }
        }

        if let alert = findUnavailableAlert(in: root) {
            let lower = alert.lowercased()
            if lower.contains("does not exist") || lower.contains("unavailable") || lower.contains("private") {
                throw PluginError(code: .notFound, message: "This playlist doesn't exist or is private.")
            }
        }

        guard let contents = root["contents"] as? [String: Any] else {
            throw PluginError(code: .notFound, message: "This playlist doesn't exist or is private.")
        }

        let headerInfo: ParsedHeaderInfo
        let sectionSources: [[String: Any]]
        if let twoCol = contents["twoColumnBrowseResultsRenderer"] as? [String: Any] {
            headerInfo = parseHeader(container: twoCol, root: root, target: target)
            sectionSources = YTMusicJSON.dictArray(twoCol, "secondaryContents", "sectionListRenderer", "contents")
        } else if let singleCol = contents["singleColumnBrowseResultsRenderer"] as? [String: Any] {
            headerInfo = parseHeader(container: singleCol, root: root, target: target)
            sectionSources = YTMusicJSON.firstTabSectionContents(in: singleCol)
        } else {
            throw PluginError(code: .notFound, message: "This playlist doesn't exist or is private.")
        }

        let shelfDict = findTrackShelf(in: sectionSources)
        let rawItems = shelfDict?["contents"] as? [[String: Any]] ?? []
        var tracks = YTMusicTrackParser.parseTrackItems(rawItems, target: target, headerInfo: headerInfo, trackIndexOffset: 0)
        let nextToken = YTMusicJSON.continuationToken(shelf: shelfDict, items: rawItems)

        if tracks.isEmpty && nextToken == nil && headerInfo.title == nil {
            throw PluginError(code: .notFound, message: "This playlist doesn't exist or is private.")
        }

        if target.kind == .album {
            for idx in tracks.indices where tracks[idx].trackNumber == nil {
                tracks[idx].trackNumber = idx + 1
            }
        }

        return ParsedBrowsePage(
            title: headerInfo.title ?? (target.kind == .album ? "YouTube Music Album" : "YouTube Music Playlist"),
            owner: headerInfo.owner,
            artworkURL: headerInfo.artworkURL,
            releaseDate: headerInfo.releaseDate,
            albumArtist: headerInfo.albumArtist,
            tracks: tracks,
            continuationToken: nextToken,
            description: target.kind == .album ? nil : playlistDescription(in: root)
        )
    }

    public static func parseBrowseContinuation(
        data: Data,
        target: YouTubeMusicTarget,
        headerInfo: ParsedHeaderInfo,
        trackIndexOffset: Int
    ) throws -> (tracks: [TrackRef], continuationToken: String?) {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw PluginError(code: .apiChanged, message: "YouTube Music continuation response is not valid JSON.")
        }

        var rawItems: [[String: Any]] = []
        var legacyShelf: [String: Any]?

        for action in YTMusicJSON.dictArray(root, "onResponseReceivedActions") {
            let items = YTMusicJSON.dictArray(action, "appendContinuationItemsAction", "continuationItems")
            rawItems.append(contentsOf: items)
        }

        if rawItems.isEmpty, let cont = root["continuationContents"] as? [String: Any] {
            let shelf = (cont["musicPlaylistShelfContinuation"] as? [String: Any])
                ?? (cont["musicShelfContinuation"] as? [String: Any])
            legacyShelf = shelf
            rawItems = shelf?["contents"] as? [[String: Any]] ?? []
        }

        var tracks = YTMusicTrackParser.parseTrackItems(rawItems, target: target, headerInfo: headerInfo, trackIndexOffset: trackIndexOffset)
        if target.kind == .album {
            for idx in tracks.indices where tracks[idx].trackNumber == nil {
                tracks[idx].trackNumber = trackIndexOffset + idx + 1
            }
        }
        let nextToken = YTMusicJSON.continuationToken(shelf: legacyShelf, items: rawItems)
        return (tracks, nextToken)
    }

    public static func parsePlaylistHTML(html: String, target: YouTubeMusicTarget) -> ParsedBrowsePage? {
        for candidate in YTMusicJSON.extractEmbeddedJSONCandidates(fromHTML: html) {
            if let data = candidate.data(using: .utf8),
               let parsed = try? parseBrowseInitial(data: data, target: target) {
                return parsed
            }
        }
        return nil
    }

    public static func headerInfo(from page: ParsedBrowsePage, target: YouTubeMusicTarget) -> ParsedHeaderInfo {
        ParsedHeaderInfo(
            title: target.kind == .album ? page.title : nil,
            owner: page.owner,
            artworkURL: target.kind == .album ? page.artworkURL : nil,
            releaseDate: target.kind == .album ? page.releaseDate : nil,
            albumArtist: target.kind == .album ? page.albumArtist : nil
        )
    }

    /// The header's description shelf (`musicDescriptionShelfRenderer`), wherever the layout puts it.
    static func playlistDescription(in root: Any) -> String? {
        guard let shelf = YTMusicJSON.findDictionary(
            named: "musicDescriptionShelfRenderer",
            in: root,
            skippingKeys: ["musicPlaylistShelfRenderer", "musicShelfRenderer"],
            maxDepth: 14
        ) else { return nil }
        return YTMusicJSON.joinedRunsText(shelf["description"])
    }

    public static func computeRevision(title: String, trackIDs: [String]) -> String {
        let payload = ([title] + trackIDs).joined(separator: "\n")
        return SHA256.hex(Data(payload.utf8))
    }

    /// Extracts the signed-in Google / YouTube account name (and handle when available) from `account/account_menu`.
    public static func extractAccountDisplayName(from json: Any) -> String? {
        if let header = YTMusicJSON.findDictionary(named: "activeAccountHeaderRenderer", in: json),
           let resolved = displayName(fromAccountHeader: header) {
            return resolved
        }
        return findAccountNameFallback(in: json)
    }

    // MARK: - Helpers

    private static func findTrackShelf(in sectionSources: [[String: Any]]) -> [String: Any]? {
        for section in sectionSources {
            if let s = (section["musicPlaylistShelfRenderer"] as? [String: Any]) ?? (section["musicShelfRenderer"] as? [String: Any]) {
                return s
            }
            for entry in YTMusicJSON.dictArray(section, "itemSectionRenderer", "contents") {
                if let s = (entry["musicPlaylistShelfRenderer"] as? [String: Any]) ?? (entry["musicShelfRenderer"] as? [String: Any]) {
                    return s
                }
            }
        }
        return nil
    }

    private static func parseHeader(container: [String: Any], root: [String: Any], target: YouTubeMusicTarget) -> ParsedHeaderInfo {
        let hdr = YTMusicJSON.browseHeaderRenderer(
            in: YTMusicJSON.firstTabSectionContents(in: container),
            root: root
        )

        let micro = YTMusicJSON.dict(root, "microformat", "microformatDataRenderer")
        let title = hdr.flatMap { YTMusicJSON.joinedRunsText($0["title"]) }
            ?? (micro?["title"] as? String).flatMap { cleanMicroTitle($0) }

        var owner: String? = (YTMusicJSON.dict(hdr, "facepile", "avatarStackViewModel", "text")?["content"] as? String)?.nilIfEmpty

        let straplineRuns = YTMusicJSON.dictArray(hdr, "straplineTextOne", "runs")
        let straplineArtists = YTMusicTrackParser.extractArtists(fromRuns: straplineRuns)
        if owner == nil, !straplineArtists.isEmpty {
            owner = straplineArtists.joined(separator: ", ")
        }

        var releaseDate: String?
        for run in YTMusicJSON.dictArray(hdr, "subtitle", "runs") {
            guard let text = (run["text"] as? String)?.nilIfEmpty, text != "•" else { continue }
            if YTMusicTrackParser.isYearOrDateString(text) {
                releaseDate = text
            } else if owner == nil && target.kind == .playlist {
                let lower = text.lowercased()
                if lower != "playlist" && lower != "chart" && lower != "album" && lower != "ep" && lower != "single" {
                    owner = text
                }
            }
        }

        let artworkURL = hdr.flatMap { YTMusicJSON.largestThumbnailURL(in: $0["thumbnail"]) }
            ?? YTMusicJSON.largestThumbnailURL(in: micro?["thumbnail"])

        return ParsedHeaderInfo(
            title: title,
            owner: owner,
            artworkURL: artworkURL,
            releaseDate: releaseDate,
            albumArtist: target.kind == .album ? straplineArtists.first : nil
        )
    }

    private static func findUnavailableAlert(in root: [String: Any]) -> String? {
        for alert in YTMusicJSON.dictArray(root, "alerts") {
            if let text = YTMusicJSON.dict(alert, "alertRenderer")?["text"],
               let msg = YTMusicJSON.joinedRunsText(text) {
                return msg
            }
        }
        return nil
    }

    private static func cleanMicroTitle(_ raw: String) -> String? {
        let suffix = " - YouTube Music"
        let cleaned = raw.hasSuffix(suffix) ? String(raw.dropLast(suffix.count)) : raw
        return cleaned.nilIfEmpty
    }

    private static func displayName(fromAccountHeader header: [String: Any]) -> String? {
        let name = YTMusicJSON.joinedRunsText(header["accountName"])
        let handle = YTMusicJSON.joinedRunsText(header["channelHandle"])
        let email = YTMusicJSON.joinedRunsText(header["email"])
        if let name {
            if let handle, !name.contains(handle) {
                return "\(name) (\(handle))"
            }
            return name
        }
        return handle ?? email
    }

    private static func findAccountNameFallback(in node: Any) -> String? {
        if let dict = node as? [String: Any] {
            if dict["accountName"] != nil, let resolved = displayName(fromAccountHeader: dict) {
                return resolved
            }
            for value in dict.values {
                if let nested = findAccountNameFallback(in: value) {
                    return nested
                }
            }
        } else if let arr = node as? [Any] {
            for element in arr {
                if let nested = findAccountNameFallback(in: element) {
                    return nested
                }
            }
        }
        return nil
    }
}
