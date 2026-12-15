import Foundation
import PluginKit

/// Parsed page of playlists from `browseId: "FEmusic_liked_playlists"`.
public struct ParsedUserPlaylistsPage: Sendable {
    public var playlists: [RemotePlaylistSummary]
    public var continuationToken: String?
}

/// Parses YouTube Music user library feeds, `/library/playlists` HTML, and playlist summary enrichments.
public enum YTMusicLibraryParser {
    public static func parseUserPlaylistsInitial(
        data: Data,
        currentDisplayName: String? = nil
    ) throws -> ParsedUserPlaylistsPage {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw PluginError(code: .apiChanged, message: "YouTube Music library response is not valid JSON.")
        }
        var playlists: [RemotePlaylistSummary] = []
        var continuation: String?
        if let contents = root["contents"] {
            collectUserPlaylists(in: contents, currentDisplayName: currentDisplayName, playlists: &playlists, continuation: &continuation)
        }
        return ParsedUserPlaylistsPage(playlists: playlists, continuationToken: continuation)
    }

    public static func parseUserPlaylistsContinuation(
        data: Data,
        currentDisplayName: String? = nil
    ) throws -> ParsedUserPlaylistsPage {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw PluginError(code: .apiChanged, message: "YouTube Music library continuation response is not valid JSON.")
        }

        var playlists: [RemotePlaylistSummary] = []
        var nextToken: String?
        if let actions = root["onResponseReceivedActions"] {
            collectUserPlaylists(in: actions, currentDisplayName: currentDisplayName, playlists: &playlists, continuation: &nextToken)
        }
        if playlists.isEmpty, let cont = root["continuationContents"] {
            collectUserPlaylists(in: cont, currentDisplayName: currentDisplayName, playlists: &playlists, continuation: &nextToken)
        }
        return ParsedUserPlaylistsPage(playlists: playlists, continuationToken: nextToken)
    }

    /// Extracts initial browse JSON embedded in `https://music.youtube.com/library/playlists` HTML.
    public static func parseLibraryHTMLPlaylists(
        html: String,
        currentDisplayName: String? = nil
    ) -> ParsedUserPlaylistsPage? {
        var collected: [RemotePlaylistSummary] = []
        var seenIDs = Set<String>()
        var continuation: String?
        for candidate in YTMusicJSON.extractEmbeddedJSONCandidates(fromHTML: html) {
            guard let data = candidate.data(using: .utf8),
                  let parsed = try? parseUserPlaylistsInitial(data: data, currentDisplayName: currentDisplayName) else {
                continue
            }
            for item in parsed.playlists where seenIDs.insert(item.id).inserted {
                collected.append(item)
            }
            if continuation == nil {
                continuation = parsed.continuationToken
            }
        }
        return collected.isEmpty ? nil : ParsedUserPlaylistsPage(playlists: collected, continuationToken: continuation)
    }

    public static func parseLikedMusicSummary(data: Data, currentDisplayName: String? = nil) -> RemotePlaylistSummary? {
        guard !YTMusicJSON.isLoggedOutResponse(data: data),
              let url = URL(string: "https://music.youtube.com/playlist?list=LM"),
              let target = try? YouTubeMusicURL.parse(url.absoluteString) else {
            return nil
        }
        let headerCount = extractTrackCountFromBrowseHeader(data: data)
        if let page = try? YTMusicBrowseParser.parseBrowseInitial(data: data, target: target) {
            let exactCount = headerCount ?? (page.continuationToken == nil && !page.tracks.isEmpty ? page.tracks.count : nil)
            return RemotePlaylistSummary(
                id: "LM",
                title: page.title.nilIfEmpty ?? "Liked Music",
                owner: page.owner ?? currentDisplayName,
                trackCount: exactCount,
                artworkURL: page.artworkURL,
                url: url,
                isLikedSongs: true,
                isOwned: true
            )
        }
        if let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           root["contents"] != nil {
            return RemotePlaylistSummary(
                id: "LM",
                title: "Liked Music",
                owner: currentDisplayName,
                trackCount: headerCount,
                artworkURL: nil,
                url: url,
                isLikedSongs: true,
                isOwned: true
            )
        }
        return nil
    }

    /// Parses playlist metadata (title, owner, track count, ownership) from an individual `browse` response (`VL...`).
    public static func parsePlaylistSummaryFromBrowse(
        id: String,
        data: Data,
        currentDisplayName: String? = nil
    ) -> RemotePlaylistSummary? {
        guard !YTMusicJSON.isLoggedOutResponse(data: data),
              let url = URL(string: "https://music.youtube.com/playlist?list=\(id)"),
              let target = try? YouTubeMusicURL.parse(url.absoluteString),
              let page = try? YTMusicBrowseParser.parseBrowseInitial(data: data, target: target) else {
            return nil
        }
        let headerCount = extractTrackCountFromBrowseHeader(data: data)
        let count = headerCount ?? (page.continuationToken == nil ? page.tracks.count : nil)
        let isOwned: Bool? = hasEditablePlaylistHeader(data: data)
            ? true
            : matchesDisplayName(page.owner, currentDisplayName: currentDisplayName)
        return RemotePlaylistSummary(
            id: id,
            title: page.title,
            owner: page.owner,
            trackCount: count,
            artworkURL: page.artworkURL,
            url: url,
            isLikedSongs: id == "LM",
            isOwned: isOwned
        )
    }

    // MARK: - Helpers

    private static func collectUserPlaylists(
        in node: Any,
        currentDisplayName: String?,
        playlists: inout [RemotePlaylistSummary],
        continuation: inout String?
    ) {
        if let array = node as? [Any] {
            for element in array {
                collectUserPlaylists(in: element, currentDisplayName: currentDisplayName, playlists: &playlists, continuation: &continuation)
            }
            return
        }
        guard let dict = node as? [String: Any] else { return }

        if let summary = parseUserPlaylistEntry(dict, currentDisplayName: currentDisplayName) {
            playlists.append(summary)
            return
        }
        if continuation == nil {
            continuation = YTMusicJSON.continuationToken(in: dict)
        }

        for (key, value) in dict where key != "header" && key != "responseContext" {
            collectUserPlaylists(in: value, currentDisplayName: currentDisplayName, playlists: &playlists, continuation: &continuation)
        }
    }

    private static func parseUserPlaylistEntry(
        _ entry: [String: Any],
        currentDisplayName: String?
    ) -> RemotePlaylistSummary? {
        if let card = entry["musicTwoRowItemRenderer"] as? [String: Any] {
            guard let targetID = extractPlaylistTargetID(from: card) else { return nil }
            return makeRemotePlaylistSummary(
                rawID: targetID,
                title: YTMusicJSON.joinedRunsText(card["title"]),
                subtitleRuns: YTMusicJSON.dictArray(card, "subtitle", "runs"),
                thumbnailObj: card["thumbnailRenderer"] ?? card["thumbnail"],
                menuObj: card["menu"],
                currentDisplayName: currentDisplayName
            )
        }
        if let row = entry["musicResponsiveListItemRenderer"] as? [String: Any] {
            let flexCols = row["flexColumns"] as? [[String: Any]] ?? []
            guard let targetID = extractPlaylistTargetID(from: row, flexCols: flexCols) else { return nil }
            let title = YTMusicJSON.joinedRunsText(
                YTMusicJSON.dict(flexCols.first, "musicResponsiveListItemFlexColumnRenderer")?["text"]
            )
            return makeRemotePlaylistSummary(
                rawID: targetID,
                title: title,
                subtitleRuns: YTMusicJSON.flexColumnRuns(at: 1, in: flexCols),
                thumbnailObj: row["thumbnail"],
                menuObj: row["menu"],
                currentDisplayName: currentDisplayName
            )
        }
        if let lockup = entry["lockupViewModel"] as? [String: Any] {
            return parseLockupEntry(lockup, currentDisplayName: currentDisplayName)
        }
        return nil
    }

    private static func parseLockupEntry(_ lockup: [String: Any], currentDisplayName: String?) -> RemotePlaylistSummary? {
        let browseID = YTMusicJSON.dict(lockup, "rendererContext", "commandContext", "onTap", "innertubeCommand", "browseEndpoint")?["browseId"] as? String
        let contentID = lockup["contentId"] as? String
        guard let targetID = browseID?.nilIfEmpty ?? contentID?.nilIfEmpty else { return nil }

        let metaVM = YTMusicJSON.dict(lockup, "metadata", "lockupMetadataViewModel")
        let title = YTMusicJSON.dict(metaVM, "title")?["content"] as? String
        var subtitleRuns: [[String: Any]] = []
        for row in YTMusicJSON.dictArray(metaVM, "metadata", "contentMetadataViewModel", "metadataRows") {
            for part in YTMusicJSON.dictArray(row, "metadataParts") {
                if let text = YTMusicJSON.dict(part, "text")?["content"] as? String, !text.isEmpty {
                    subtitleRuns.append(["text": text])
                }
            }
        }
        let imgVM = YTMusicJSON.dict(lockup, "contentImage", "collectionThumbnailViewModel", "primaryThumbnail", "thumbnailViewModel")
            ?? YTMusicJSON.dict(lockup, "contentImage", "thumbnailViewModel")
        let sources = YTMusicJSON.dictArray(imgVM, "image", "sources")
        let thumbObj: Any? = sources.isEmpty ? nil : ["thumbnails": sources]
        return makeRemotePlaylistSummary(
            rawID: targetID,
            title: title,
            subtitleRuns: subtitleRuns,
            thumbnailObj: thumbObj,
            menuObj: nil,
            currentDisplayName: currentDisplayName
        )
    }

    private static func extractPlaylistTargetID(from renderer: [String: Any], flexCols: [[String: Any]] = []) -> String? {
        if let browseID = (YTMusicJSON.dict(renderer, "navigationEndpoint", "browseEndpoint")?["browseId"] as? String)?.nilIfEmpty {
            return browseID
        }
        if let plID = (YTMusicJSON.dict(renderer, "navigationEndpoint", "watchPlaylistEndpoint")?["playlistId"] as? String)?.nilIfEmpty {
            return plID
        }
        for run in YTMusicJSON.dictArray(renderer, "title", "runs") + YTMusicJSON.flexColumnRuns(at: 0, in: flexCols) {
            if let browseID = (YTMusicJSON.dict(run, "navigationEndpoint", "browseEndpoint")?["browseId"] as? String)?.nilIfEmpty {
                return browseID
            }
        }
        let overlay = renderer["thumbnailOverlay"] ?? renderer["overlay"]
        if let ep = YTMusicJSON.dict(overlay, "musicItemThumbnailOverlayRenderer", "content", "musicPlayButtonRenderer", "playNavigationEndpoint", "watchPlaylistEndpoint"),
           let plID = (ep["playlistId"] as? String)?.nilIfEmpty {
            return plID
        }
        return nil
    }

    private static func makeRemotePlaylistSummary(
        rawID: String,
        title: String?,
        subtitleRuns: [[String: Any]],
        thumbnailObj: Any?,
        menuObj: Any?,
        currentDisplayName: String?
    ) -> RemotePlaylistSummary? {
        let cleanID: String
        if rawID == "FEmusic_liked_videos" || rawID == "VLLM" || rawID == "LM" {
            cleanID = "LM"
        } else if rawID == "VLSE" || rawID == "SE" {
            return nil
        } else if rawID.hasPrefix("VL"), rawID.count > 2 {
            cleanID = YouTubeMusicURL.stripVLPrefix(rawID)
        } else if rawID.hasPrefix("PL") || rawID.hasPrefix("RDCLAK5uy_") || rawID.hasPrefix("OLAK5uy_") {
            cleanID = rawID
        } else {
            return nil
        }

        guard YouTubeMusicURL.isValidID(cleanID),
              let cleanTitle = title?.nilIfEmpty,
              let url = URL(string: "https://music.youtube.com/playlist?list=\(cleanID)") else {
            return nil
        }

        var owner: String?
        var trackCount: Int?
        var markedPrivateOrOwned = false
        let rawSegments = subtitleRuns
            .compactMap { $0["text"] as? String }
            .flatMap { $0.replacingOccurrences(of: "·", with: "•").components(separatedBy: "•") }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        for seg in rawSegments {
            let lower = seg.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            if lower == "playlist" || lower == "auto playlist" || lower == "playlist automatique" {
                continue
            }
            if lower == "private" || lower == "privee" || lower == "unlisted" || lower == "non repertoriee" || lower == "public" || lower == "publique" {
                markedPrivateOrOwned = true
                continue
            }
            if let parsedCount = parsePlaylistTrackCount(seg) {
                trackCount = parsedCount
                continue
            }
            if owner == nil {
                owner = seg
            }
        }

        let isLiked = (cleanID == "LM")
        let isOwned: Bool? = (isLiked || markedPrivateOrOwned || hasOwnedPlaylistMenu(menuObj))
            ? true
            : matchesDisplayName(owner, currentDisplayName: currentDisplayName)

        return RemotePlaylistSummary(
            id: cleanID,
            title: cleanTitle,
            owner: owner,
            trackCount: trackCount,
            artworkURL: YTMusicJSON.largestThumbnailURL(in: thumbnailObj),
            url: url,
            isLikedSongs: isLiked,
            isOwned: isOwned
        )
    }

    private static func hasOwnedPlaylistMenu(_ menuObj: Any?) -> Bool {
        for item in YTMusicJSON.dictArray(menuObj, "menuRenderer", "items") {
            if let icon = YTMusicJSON.dict(item, "menuNavigationItemRenderer", "icon")?["iconType"] as? String,
               icon == "DELETE" || icon == "EDIT" {
                return true
            }
            if let ep = YTMusicJSON.dict(item, "menuServiceItemRenderer", "serviceEndpoint") {
                if ep["deletePlaylistEndpoint"] != nil || ep["playlistEditEndpoint"] != nil {
                    return true
                }
                if let confirm = YTMusicJSON.dict(ep, "confirmDialogEndpoint", "content"),
                   YTMusicJSON.findDictionary(named: "deletePlaylistEndpoint", in: confirm) != nil {
                    return true
                }
            }
        }
        return false
    }

    private static func matchesDisplayName(_ owner: String?, currentDisplayName: String?) -> Bool? {
        guard let currentDisplayName = currentDisplayName?.nilIfEmpty,
              let owner = owner?.nilIfEmpty else {
            return nil
        }
        return owner.caseInsensitiveCompare(currentDisplayName) == .orderedSame
    }

    private static func extractTrackCountFromBrowseHeader(data: Data) -> Int? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let twoCol = YTMusicJSON.dict(root, "contents", "twoColumnBrowseResultsRenderer")
        let firstTab = YTMusicJSON.firstTabSectionContents(in: twoCol)
        guard let hdr = YTMusicJSON.browseHeaderRenderer(in: firstTab, root: root) else { return nil }
        for key in ["secondSubtitle", "subtitle"] {
            for run in YTMusicJSON.dictArray(hdr, key, "runs") {
                if let text = run["text"] as? String, let count = parsePlaylistTrackCount(text) {
                    return count
                }
            }
        }
        return nil
    }

    private static func hasEditablePlaylistHeader(data: Data) -> Bool {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return false }
        if YTMusicJSON.dict(root, "header")?["musicEditablePlaylistDetailHeaderRenderer"] != nil {
            return true
        }
        let twoCol = YTMusicJSON.dict(root, "contents", "twoColumnBrowseResultsRenderer")
        return YTMusicJSON.firstTabSectionContents(in: twoCol).contains {
            $0["musicEditablePlaylistDetailHeaderRenderer"] != nil
        }
    }

    private static func parsePlaylistTrackCount(_ text: String) -> Int? {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        let keywords = ["song", "track", "video", "titre", "chanson", "morceau", "element", "musique"]
        guard keywords.contains(where: { folded.contains($0) }) else { return nil }
        let digits = text.unicodeScalars.filter { CharacterSet.decimalDigits.contains($0) }
        guard !digits.isEmpty else { return nil }
        return Int(String(String.UnicodeScalarView(digits)))
    }
}
