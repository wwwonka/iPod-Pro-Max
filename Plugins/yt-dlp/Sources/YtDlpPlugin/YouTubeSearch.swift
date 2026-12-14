import Foundation
import PluginKit

/// Searches YouTube Music and YouTube via yt-dlp, parses JSON results, and scores candidates (`YTD-3`).
struct YouTubeSearch: Sendable {
    private let ytDlp: URL
    private let deno: URL?
    private let tempDir: String?
    private let access: YouTubeAccess
    private let onNeedsUpdate: (@Sendable () -> Void)?
    private let runProcess: ProcessRunner.Execute

    init(
        ytDlp: URL,
        deno: URL?,
        tempDir: String?,
        access: YouTubeAccess,
        onNeedsUpdate: (@Sendable () -> Void)? = nil,
        runProcess: @escaping ProcessRunner.Execute = { try await ProcessRunner.run(executable: $0, arguments: $1, onStdoutLine: $2) }
    ) {
        self.ytDlp = ytDlp
        self.deno = deno
        self.tempDir = tempDir
        self.access = access
        self.onNeedsUpdate = onNeedsUpdate
        self.runProcess = runProcess
    }

    func search(
        track: TrackRef,
        onPartialCandidates: @escaping @Sendable ([Candidate]) async -> Void
    ) async throws -> [Candidate] {
        let artist = Self.primaryArtist(from: track.artists.first ?? "")

        // Direct lookup when the track comes from YouTube Music with an exact video ID.
        if track.source == "youtube-music", !track.sourceID.isEmpty {
            let directURL = (track.isVideo == true)
                ? "https://www.youtube.com/watch?v=\(track.sourceID)"
                : "https://music.youtube.com/watch?v=\(track.sourceID)"
            if let direct = try? await executeQuery(
                target: directURL,
                isYTMusic: track.isVideo != true,
                primaryArtist: artist,
                track: track,
                directVideoLookup: true
            ), !direct.isEmpty {
                await onPartialCandidates(direct)
                if track.isVideo == true || direct.contains(where: { Self.isPlausibleMatch($0, for: track) }) {
                    return direct
                }
            }
        }

        let cleanTitle = Self.cleanSearchText(track.title)
        let combined = [artist, cleanTitle].filter { !$0.isEmpty }.joined(separator: " ")
        let preferVideo = Self.isVideoVersionTrack(track)

        let generalSearch = if !artist.isEmpty && !cleanTitle.isEmpty {
            preferVideo ? "ytsearch5:\"\(artist) \(cleanTitle)\"" : "ytsearch5:\"\(artist) - \(cleanTitle)\""
        } else {
            "ytsearch5:\"\(cleanTitle.isEmpty ? track.title : cleanTitle)\""
        }
        let encodedQuery = combined.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? combined
        let ytMusicURL = "https://music.youtube.com/search?q=\(encodedQuery)"

        if preferVideo {
            // Video-qualified tracks (`Official Video`, `Music Video`, etc.) search general YouTube first
            // so the video audio is preferred over studio `- Topic` album uploads.
            let videoResults = try await executeQuery(
                target: generalSearch,
                isYTMusic: false,
                primaryArtist: artist,
                track: track,
                preferVideo: true
            )
            if videoResults.contains(where: { Self.isPlausibleMatch($0, for: track) }) {
                await onPartialCandidates(videoResults)
                return videoResults
            }

            try Task.checkCancellation()

            let ytMusicResults = try await executeQuery(
                target: ytMusicURL,
                isYTMusic: true,
                primaryArtist: artist,
                track: track,
                preferVideo: true
            )
            let combinedOut = Self.mergeUnique(primary: videoResults, secondary: ytMusicResults)
            if !combinedOut.isEmpty {
                await onPartialCandidates(combinedOut)
            }
            return combinedOut
        }

        // 1. Primary query: YouTube Music search (`- Topic` and album tracks).
        let primaryResults = try await executeQuery(
            target: ytMusicURL,
            isYTMusic: true,
            primaryArtist: artist,
            track: track,
            preferVideo: false
        )
        if primaryResults.contains(where: { Self.isPlausibleMatch($0, for: track) }) {
            await onPartialCandidates(primaryResults)
            return primaryResults
        }

        try Task.checkCancellation()

        // 2. Fallback query: general YouTube search (`ytsearch5:"<primaryArtist> - <title>"`).
        let fallbackResults = try await executeQuery(
            target: generalSearch,
            isYTMusic: false,
            primaryArtist: artist,
            track: track,
            preferVideo: false
        )
        let combinedOut = Self.mergeUnique(primary: fallbackResults, secondary: primaryResults)
        if !combinedOut.isEmpty {
            await onPartialCandidates(combinedOut)
        }
        return combinedOut
    }

    private func executeQuery(
        target: String,
        isYTMusic: Bool,
        primaryArtist: String,
        track: TrackRef,
        directVideoLookup: Bool = false,
        preferVideo: Bool = false
    ) async throws -> [Candidate] {
        var args = ["--dump-json", "--no-warnings"]
        if directVideoLookup {
            args.append("--no-playlist")
        } else {
            args += ["--flat-playlist", "--playlist-items", isYTMusic ? "1-10" : "1-5"]
        }
        if let deno {
            args += ["--js-runtimes", "deno:\(deno.path)"]
        }
        args.append(target)

        // A plain search needs no account; only what reads a video does.
        let reader = directVideoLookup ? access : YouTubeAccess()
        let result = try await reader.signedIn(in: tempDir) { try await runProcess(ytDlp, $0 + args, nil) }
        if result.exitCode != 0 {
            throw YtDlpFailure.classify(
                stdout: result.stdout,
                stderr: result.stderr,
                usesAccount: reader.usesAccount,
                defaultMessage: "yt-dlp search failed.",
                onNeedsUpdate: onNeedsUpdate
            )
        }

        var candidates: [Candidate] = []
        var seenTokens = Set<String>()
        for line in result.stdout.split(whereSeparator: \.isNewline) {
            try Task.checkCancellation()
            guard let data = String(line).data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let candidate = Self.parseEntry(
                    json,
                    isYTMusic: isYTMusic,
                    primaryArtist: primaryArtist,
                    fallbackTrack: track,
                    preferVideo: preferVideo
                  ) else {
                continue
            }
            if seenTokens.insert(candidate.token).inserted {
                candidates.append(candidate)
            }
        }
        return candidates
    }

    private static func mergeUnique(primary: [Candidate], secondary: [Candidate]) -> [Candidate] {
        var out = primary
        for c in secondary where !out.contains(where: { $0.token == c.token }) {
            out.append(c)
        }
        return out
    }

    // MARK: - JSON Parsing & Candidate Mapping

    static func parseEntry(
        _ json: [String: Any],
        isYTMusic: Bool,
        primaryArtist: String,
        fallbackTrack: TrackRef,
        preferVideo: Bool = false
    ) -> Candidate? {
        let ieKey = (json["ie_key"] as? String) ?? ""
        if ieKey == "YoutubeTab" { return nil }
        let entryType = (json["_type"] as? String) ?? ""
        if entryType == "playlist" { return nil }

        guard let id = json["id"] as? String, !id.isEmpty else { return nil }
        let rawTitle = (json["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !rawTitle.isEmpty else { return nil }

        // Skip age-gated / unavailable / upcoming premiere entries
        if let ageLimit = json["age_limit"] as? Int, ageLimit >= 18 { return nil }
        if let availability = (json["availability"] as? String)?.lowercased(),
           ["needs_auth", "subscriber_only", "premium_only", "unavailable"].contains(availability) {
            return nil
        }
        if let liveStatus = (json["live_status"] as? String)?.lowercased(),
           liveStatus == "is_upcoming" {
            return nil
        }

        let videoURL = (json["webpage_url"] as? String)
            ?? (json["url"] as? String).flatMap { $0.hasPrefix("http") ? $0 : nil }
            ?? "https://www.youtube.com/watch?v=\(id)"

        let channel = ((json["channel"] as? String) ?? (json["uploader"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let durationSec = (json["duration"] as? Double) ?? (json["duration"] as? Int).map(Double.init)
        let durationMs = durationSec.map { Int(($0 * 1000.0).rounded()) }
        let (bestContainer, bestBitrate) = extractBestAudioInfo(from: json)

        let displayName = channel.isEmpty ? rawTitle : "\(rawTitle) — \(channel)"
        let hint = computeHint(isYTMusic: isYTMusic, channel: channel, primaryArtist: primaryArtist, preferVideo: preferVideo)

        return Candidate(
            resolver: "yt-dlp",
            token: videoURL,
            displayName: displayName,
            title: rawTitle,
            artist: channel.isEmpty ? nil : channel,
            album: fallbackTrack.album,
            durationMs: durationMs,
            container: bestContainer,
            codec: bestContainer == "opus" ? "opus" : "aac",
            bitrateKbps: bestBitrate,
            availability: Availability(freeSlot: true, queueLength: 0, speedBytesPerSec: 0),
            hint: hint
        )
    }

    private static func extractBestAudioInfo(from json: [String: Any]) -> (container: String, bitrateKbps: Int?) {
        if let abr = (json["abr"] as? Double) ?? (json["abr"] as? Int).map(Double.init), abr > 0 {
            let ext = ((json["ext"] as? String) ?? "m4a").lowercased()
            let container = ext == "webm" ? "webm" : "m4a"
            return (container, Int(abr.rounded()))
        }
        return ("m4a", nil)
    }

    private static func channelMatchesArtist(_ lowerChannel: String, primaryArtist: String) -> Bool {
        let cleanArtist = primaryArtist.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanArtist.isEmpty else { return false }
        let normalizedChannel = lowerChannel.replacingOccurrences(of: " ", with: "")
        let normalizedArtist = cleanArtist.replacingOccurrences(of: " ", with: "")
        return lowerChannel == cleanArtist || normalizedChannel == "\(normalizedArtist)vevo" || lowerChannel.contains(cleanArtist)
    }

    private static func computeHint(isYTMusic: Bool, channel: String, primaryArtist: String, preferVideo: Bool = false) -> Double {
        let lowerChannel = channel.lowercased()
        if preferVideo {
            if lowerChannel.hasSuffix("- topic") { return 0.2 }
            if channelMatchesArtist(lowerChannel, primaryArtist: primaryArtist) { return 0.9 }
            return isYTMusic ? 0.3 : 0.6
        }
        if isYTMusic || lowerChannel.hasSuffix("- topic") { return 0.9 }
        if channelMatchesArtist(lowerChannel, primaryArtist: primaryArtist) { return 0.6 }
        return 0.3
    }

    static func isVideoVersionTrack(_ track: TrackRef) -> Bool {
        let markers = [
            "official music video",
            "official lyric video",
            "official video",
            "music video",
            "lyric video",
            "video version",
            "clip officiel",
            "official clip",
        ]
        for raw in [track.title, track.album].compactMap({ $0?.lowercased() }) where !raw.isEmpty {
            let collapsed = raw
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            let padded = " " + collapsed + " "
            if markers.contains(where: { padded.contains(" \($0) ") }) {
                return true
            }
            if raw.contains("(video)") || raw.contains("[video]") || raw.contains("(clip)") || raw.contains("[clip]") {
                return true
            }
        }
        return false
    }

    static func isPlausibleMatch(_ candidate: Candidate, for track: TrackRef) -> Bool {
        if let cMs = candidate.durationMs, let tMs = track.durationMs, cMs > 0, tMs > 0 {
            if abs(cMs - tMs) > 5000 { return false }
        }
        let text = ((candidate.title ?? "") + " " + candidate.displayName).lowercased()
        let forbidden = ["live", "cover", "karaoke", "nightcore", "sped up", "slowed"]
        let refLower = (track.title + " " + (track.album ?? "")).lowercased()
        for word in forbidden where text.contains(word) && !refLower.contains(word) {
            return false
        }
        let titleWords = track.title.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 3 && $0 != "the" && $0 != "and" }
        guard !titleWords.isEmpty else { return true }
        return titleWords.allSatisfy { text.contains($0) }
    }

    private static func primaryArtist(from raw: String) -> String {
        let separators = [",", " feat.", " feat ", " ft.", " ft ", " featuring ", " & ", " x "]
        var earliest = raw.endIndex
        let fold = raw.lowercased()
        for sep in separators {
            if let range = fold.range(of: sep) {
                let offset = fold.distance(from: fold.startIndex, to: range.lowerBound)
                let idx = raw.index(raw.startIndex, offsetBy: offset)
                if idx < earliest { earliest = idx }
            }
        }
        return String(raw[..<earliest]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func cleanSearchText(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\\((feat|ft|with)\\.[^)]*\\)", with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "\\[(feat|ft|with)\\.[^\\]]*\\]", with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
