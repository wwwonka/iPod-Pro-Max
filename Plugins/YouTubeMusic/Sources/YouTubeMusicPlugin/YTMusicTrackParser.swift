import Foundation
import PluginKit

/// Parses YouTube Music track rows (`musicResponsiveListItemRenderer`) and search results.
public enum YTMusicTrackParser {
    private static let nonArtistSeparators: Set<String> = [" • ", "•", ", ", ",", " & ", "&", " / ", "/", " - "]

    static func parseTrackItems(
        _ rawItems: [[String: Any]],
        target: YouTubeMusicTarget,
        headerInfo: YTMusicBrowseParser.ParsedHeaderInfo,
        trackIndexOffset: Int
    ) -> [TrackRef] {
        var out: [TrackRef] = []
        let albumDefaults: YTMusicBrowseParser.ParsedHeaderInfo? = (target.kind == .album) ? headerInfo : nil
        for (idx, item) in rawItems.enumerated() {
            guard let renderer = item["musicResponsiveListItemRenderer"] as? [String: Any] else { continue }
            if let track = parseTrackRenderer(
                renderer,
                albumDefaults: albumDefaults,
                fallbackTrackNum: target.kind == .album ? (trackIndexOffset + idx + 1) : nil
            ) {
                out.append(track)
            }
        }
        return out
    }

    static func parseTrackRenderer(
        _ renderer: [String: Any],
        albumDefaults: YTMusicBrowseParser.ParsedHeaderInfo?,
        fallbackTrackNum: Int?
    ) -> TrackRef? {
        let itemData = renderer["playlistItemData"] as? [String: Any]
        let videoID = (itemData?["videoId"] as? String)
            ?? extractWatchVideoID(from: renderer)
            ?? ""
        guard !videoID.isEmpty else { return nil }

        let setVideoID = (itemData?["playlistSetVideoId"] as? String)
            ?? extractSetVideoIDFromMenu(renderer["menu"])

        let flexCols = renderer["flexColumns"] as? [[String: Any]] ?? []
        let col0Runs = YTMusicJSON.flexColumnRuns(at: 0, in: flexCols)
        guard let title = col0Runs.compactMap({ $0["text"] as? String }).joined().nilIfEmpty else {
            return nil
        }

        // Col 1 holds "Artist • Album • 3:34" or "Artist"; Col 2 may hold Album, date, or play count.
        let col1 = parseMetadataRuns(YTMusicJSON.flexColumnRuns(at: 1, in: flexCols))
        let col2 = parseMetadataRuns(YTMusicJSON.flexColumnRuns(at: 2, in: flexCols))

        var artists = col1.artists
        var album = col1.album ?? col2.album
        let durationMs = col1.durationMs ?? col2.durationMs ?? fixedColumnDurationMs(in: renderer)

        if artists.isEmpty, let fallbackArtist = albumDefaults?.albumArtist {
            artists = [fallbackArtist]
        }
        if album == nil, let defaultAlbum = albumDefaults?.title {
            album = defaultAlbum
        }

        let explicit = hasExplicitBadge(in: renderer["badges"])
        let artworkURL = YTMusicJSON.largestThumbnailURL(in: renderer["thumbnail"]) ?? albumDefaults?.artworkURL
        let trackNum = YTMusicJSON.joinedRunsText(renderer["index"]).flatMap { Int($0) } ?? fallbackTrackNum

        let videoType = extractWatchVideoType(from: renderer)
        let authenticity: TrackAuthenticity? = {
            if let videoType {
                switch videoType {
                case "MUSIC_VIDEO_TYPE_ATV": return .officialAudio
                case "MUSIC_VIDEO_TYPE_OMV", "MUSIC_VIDEO_TYPE_OFFICIAL_SOURCE_MUSIC": return .officialVideo
                default: if videoType.hasPrefix("MUSIC_VIDEO_TYPE_") { return .unofficial }
                }
            }
            if albumDefaults == nil && album == nil && hasYouTubeVideoThumbnail(in: renderer["thumbnail"]) {
                return .unofficial
            }
            return nil
        }()
        let isVideo = authenticity.map { $0 != .officialAudio }

        return TrackRef(
            source: "youtube-music",
            sourceID: videoID,
            title: videoType == "MUSIC_VIDEO_TYPE_OMV" ? songTitle(ofClip: title) : title,
            artists: artists,
            album: album,
            albumArtist: albumDefaults?.albumArtist ?? artists.first,
            trackNumber: trackNum,
            discNumber: 1,
            durationMs: durationMs,
            isrc: nil,
            releaseDate: albumDefaults?.releaseDate,
            artworkURL: artworkURL,
            explicit: explicit,
            remoteItemUID: setVideoID,
            isVideo: isVideo,
            authenticity: authenticity
        )
    }

    // MARK: - Search & Matching

    public static func parseSearchTracks(data: Data) throws -> [TrackRef] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw PluginError(code: .apiChanged, message: "YouTube Music search response is not valid JSON.")
        }
        let tabs = YTMusicJSON.dictArray(root, "contents", "tabbedSearchResultsRenderer", "tabs")
        var results: [TrackRef] = []
        for tab in tabs {
            let sections = YTMusicJSON.dictArray(tab, "tabRenderer", "content", "sectionListRenderer", "contents")
            for section in sections {
                let contents = YTMusicJSON.dictArray(section, "musicShelfRenderer", "contents")
                for entry in contents {
                    if let renderer = entry["musicResponsiveListItemRenderer"] as? [String: Any],
                       let track = parseTrackRenderer(renderer, albumDefaults: nil, fallbackTrackNum: nil) {
                        results.append(track)
                    }
                }
            }
        }
        return results
    }

    public static func selectBestMatch(
        candidates: [TrackRef],
        input: PlaylistAddTrackInput
    ) -> TrackRef? {
        guard !candidates.isEmpty else { return nil }
        let wantedTitle = normalizeMatchString(input.title)
        let wantedArtist = normalizeMatchString(input.artist)
        let wantedAlbum = input.album.map(normalizeMatchString)

        let rejectModifiers = ["remix", "live", "karaoke", "instrumental", "cover", "sped up", "slowed", "reverb", "8d", "nightcore"]
        let wantedTokens = wantedTitle + " " + (wantedAlbum ?? "")

        var best: TrackRef?
        var bestScore = Int.min

        for cand in candidates {
            let candTitle = normalizeMatchString(cand.title)
            let candArtists = cand.artists.map(normalizeMatchString)
            let candAlbum = cand.album.map(normalizeMatchString)
            var score = 0

            if candTitle == wantedTitle {
                score += 60
            } else if candTitle.contains(wantedTitle) || wantedTitle.contains(candTitle) {
                score += 30
            } else {
                score -= 25
            }

            if !wantedArtist.isEmpty {
                if candArtists.contains(where: { $0 == wantedArtist }) {
                    score += 45
                } else if candArtists.contains(where: { $0.contains(wantedArtist) || wantedArtist.contains($0) }) {
                    score += 25
                } else {
                    score -= 30
                }
            }

            if let wantedAlbum, !wantedAlbum.isEmpty, let candAlbum, !candAlbum.isEmpty,
               candAlbum == wantedAlbum || candAlbum.contains(wantedAlbum) || wantedAlbum.contains(candAlbum) {
                score += 12
            }

            if let wantedMs = input.durationMs, wantedMs > 0, let candMs = cand.durationMs, candMs > 0 {
                let diffSec = abs(wantedMs - candMs) / 1000
                if diffSec <= 2 { score += 15 }
                else if diffSec <= 5 { score += 8 }
                else if diffSec > 20 { score -= 25 }
            }

            for mod in rejectModifiers where candTitle.contains(mod) && !wantedTokens.contains(mod) {
                score -= 40
            }

            if score > bestScore {
                bestScore = score
                best = cand
            }
        }

        // Reject completely unrelated hits.
        return bestScore >= 20 ? best : nil
    }

    // MARK: - Formatting & Helpers

    /// An official clip is listed as its song: without "(Official Video)" and the like.
    static func songTitle(ofClip title: String) -> String {
        let mention = #"\s*[\(\[][^\(\)\[\]]*\b(official|officiel|music video|lyrics? video|video ?clip)\b[^\(\)\[\]]*[\)\]]"#
        let song = title.replacingOccurrences(of: mention, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespaces)
        return song.isEmpty ? title : song
    }

    public static func parseDurationMs(_ raw: String) -> Int? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3 else { return nil }
        let nums = parts.compactMap { Int($0) }
        guard nums.count == parts.count, nums.allSatisfy({ $0 >= 0 }) else { return nil }
        let seconds: Int
        if nums.count == 2 {
            guard nums[1] < 60 else { return nil }
            seconds = nums[0] * 60 + nums[1]
        } else {
            guard nums[1] < 60 && nums[2] < 60 else { return nil }
            seconds = nums[0] * 3600 + nums[1] * 60 + nums[2]
        }
        return seconds > 0 ? seconds * 1000 : nil
    }

    static func extractArtists(fromRuns runs: [[String: Any]]) -> [String] {
        runs.compactMap { run -> String? in
            guard let text = run["text"] as? String else { return nil }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || nonArtistSeparators.contains(text) || nonArtistSeparators.contains(trimmed) {
                return nil
            }
            return trimmed
        }
    }

    static func isYearOrDateString(_ s: String) -> Bool {
        if s.count == 4, let yr = Int(s), (1900...2100).contains(yr) {
            return true
        }
        let lower = s.lowercased()
        let months = ["jan ", "feb ", "mar ", "apr ", "may ", "jun ", "jul ", "aug ", "sep ", "oct ", "nov ", "dec "]
        return months.contains(where: { lower.hasPrefix($0) })
    }

    private struct MetadataRunsResult {
        var artists: [String] = []
        var album: String?
        var durationMs: Int?
    }

    private static func parseMetadataRuns(_ runs: [[String: Any]]) -> MetadataRunsResult {
        var res = MetadataRunsResult()
        var currentSegmentIndex = 0
        for run in runs {
            guard let text = run["text"] as? String else { continue }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            if text == " • " || trimmed == "•" {
                currentSegmentIndex += 1
                continue
            }
            if nonArtistSeparators.contains(text) || nonArtistSeparators.contains(trimmed) {
                continue
            }

            let browse = YTMusicJSON.dict(run, "navigationEndpoint", "browseEndpoint")
            let browseID = browse?["browseId"] as? String ?? ""
            let pageType = YTMusicJSON.dict(browse, "browseEndpointContextSupportedConfigs", "browseEndpointContextMusicConfig")?["pageType"] as? String ?? ""

            if browseID.hasPrefix("MPREb_") || pageType == "MUSIC_PAGE_TYPE_ALBUM" {
                if res.album == nil { res.album = trimmed }
                continue
            }
            if browseID.hasPrefix("UC") || pageType == "MUSIC_PAGE_TYPE_ARTIST" {
                res.artists.append(trimmed)
                continue
            }
            if let dur = parseDurationMs(trimmed) {
                res.durationMs = dur
                continue
            }
            if trimmed.lowercased().hasSuffix("plays") || trimmed.lowercased().hasSuffix("views") || isYearOrDateString(trimmed) {
                continue
            }

            // Heuristic fallback when artist has no linked browseId (e.g. "Topic" / compilation / unlinked artist):
            if currentSegmentIndex == 0 {
                res.artists.append(trimmed)
            } else if currentSegmentIndex == 1 && res.album == nil && browseID.isEmpty && !trimmed.contains(" • ") {
                res.album = trimmed
            }
        }
        return res
    }

    private static func fixedColumnDurationMs(in renderer: [String: Any]) -> Int? {
        for fc in YTMusicJSON.dictArray(renderer, "fixedColumns") {
            if let fixed = fc["musicResponsiveListItemFixedColumnRenderer"] as? [String: Any],
               let durText = YTMusicJSON.joinedRunsText(fixed["text"]),
               let parsed = parseDurationMs(durText) {
                return parsed
            }
        }
        return nil
    }

    private static func watchEndpoints(in renderer: [String: Any], includeTopLevel: Bool) -> [[String: Any]] {
        var endpoints: [[String: Any]] = []
        if let overlayEP = YTMusicJSON.dict(
            renderer,
            "overlay",
            "musicItemThumbnailOverlayRenderer",
            "content",
            "musicPlayButtonRenderer",
            "playNavigationEndpoint",
            "watchEndpoint"
        ) {
            endpoints.append(overlayEP)
        }
        for run in YTMusicJSON.flexColumnRuns(at: 0, in: YTMusicJSON.dictArray(renderer, "flexColumns")) {
            if let ep = YTMusicJSON.dict(run, "navigationEndpoint", "watchEndpoint") {
                endpoints.append(ep)
            }
        }
        if includeTopLevel, let topEP = YTMusicJSON.dict(renderer, "navigationEndpoint", "watchEndpoint") {
            endpoints.append(topEP)
        }
        return endpoints
    }

    private static func extractWatchVideoID(from renderer: [String: Any]) -> String? {
        for ep in watchEndpoints(in: renderer, includeTopLevel: false) {
            if let vid = ep["videoId"] as? String { return vid }
        }
        return nil
    }

    private static func extractWatchVideoType(from renderer: [String: Any]) -> String? {
        for ep in watchEndpoints(in: renderer, includeTopLevel: true) {
            if let vt = YTMusicJSON.dict(ep, "watchEndpointMusicSupportedConfigs", "watchEndpointMusicConfig")?["musicVideoType"] as? String {
                return vt
            }
        }
        return nil
    }

    private static func hasYouTubeVideoThumbnail(in obj: Any?) -> Bool {
        for entry in YTMusicJSON.thumbnails(in: obj) {
            if let urlStr = entry["url"] as? String,
               urlStr.contains("i.ytimg.com/vi") || urlStr.contains("ytimg.com/vi_webp") {
                return true
            }
            if let w = entry["width"] as? Int, let h = entry["height"] as? Int, h > 0, w > Int(Double(h) * 1.2) {
                return true
            }
        }
        return false
    }

    private static func extractSetVideoIDFromMenu(_ menuObj: Any?) -> String? {
        for item in YTMusicJSON.dictArray(menuObj, "menuRenderer", "items") {
            let actions = YTMusicJSON.dictArray(item, "menuServiceItemRenderer", "serviceEndpoint", "playlistEditEndpoint", "actions")
            for act in actions {
                if let setID = (act["setVideoId"] as? String)?.nilIfEmpty {
                    return setID
                }
            }
        }
        return nil
    }

    private static func hasExplicitBadge(in badgesObj: Any?) -> Bool {
        guard let badges = badgesObj as? [[String: Any]] else { return false }
        return badges.contains {
            YTMusicJSON.dict($0, "musicInlineBadgeRenderer", "icon")?["iconType"] as? String == "MUSIC_EXPLICIT_BADGE"
        }
    }

    private static func normalizeMatchString(_ s: String) -> String {
        let folded = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "&", with: " and ")
        var scalars: [UnicodeScalar] = []
        var lastSpace = true
        for sc in folded.unicodeScalars {
            if CharacterSet.alphanumerics.contains(sc) {
                scalars.append(sc)
                lastSpace = false
            } else if !lastSpace {
                scalars.append(" ")
                lastSpace = true
            }
        }
        return String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespaces)
    }
}
