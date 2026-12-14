import Foundation
import iPodKit
import MediaKit
import PluginKit

/// Core-side lyrics validation, script filtering, LRC conversion, local LRC storage, and
/// negative cache (`Docs/_Specs/feature-lyrics.md`). Plug-ins report raw matches; core decides.
public enum LyricsFilter: Sendable {
    public enum ValidatedLyrics: Equatable, Sendable {
        case lyrics(plainText: String, syncedLRC: String?, source: String)
        case instrumental(source: String)
    }

    public static func isCJK(_ scalar: UnicodeScalar) -> Bool {
        switch scalar.value {
        case 0x4E00...0x9FFF,   // CJK Unified Ideographs
             0x3400...0x4DBF,   // CJK Extension A
             0x20000...0x2A6DF, // CJK Extension B
             0x3040...0x309F,   // Hiragana
             0x30A0...0x30FF,   // Katakana
             0xAC00...0xD7AF,   // Hangul Syllables
             0x1100...0x11FF:   // Hangul Jamo
            return true
        default:
            return false
        }
    }

    public static func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains(where: isCJK)
    }

    /// Rejects non-CJK songs matched to CJK translations/homonyms (>= 20% CJK characters),
    /// and optionally rejects CJK songs matched solely to Romanized/non-CJK text in batch mode.
    public static func passesScriptFilter(
        query: LyricsQuery,
        lyrics: String,
        rejectNonCJKForCJKQuery: Bool = true
    ) -> Bool {
        let queryText = [query.title, query.artist, query.album].compactMap { $0 }.joined(separator: " ")
        let queryTitleArtist = [query.title, query.artist].compactMap { $0 }.joined(separator: " ")
        let queryHasCJK = containsCJK(queryText)

        var cjkCount = 0
        var letterCount = 0
        for scalar in lyrics.unicodeScalars where scalar.properties.isAlphabetic || isCJK(scalar) {
            letterCount += 1
            if isCJK(scalar) { cjkCount += 1 }
        }
        guard letterCount > 0 else { return false }

        if !queryHasCJK {
            return Double(cjkCount) / Double(letterCount) < 0.20
        }
        if rejectNonCJKForCJKQuery && containsCJK(queryTitleArtist) && cjkCount == 0 {
            return false
        }
        return true
    }

    public static func isTruncationBanner(_ text: String) -> Bool {
        let bannerHints = [
            "lyrics is not for commercial use",
            "not for commercial use",
            "*******",
            "powered by www.musixmatch.com",
        ]
        let nonEmptyLines = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let contentLines = nonEmptyLines.filter { line in
            let l = line.lowercased()
            return !bannerHints.contains(where: { l.contains($0) })
        }
        if nonEmptyLines.contains(where: { line in bannerHints.contains(where: { line.lowercased().contains($0) }) }) {
            return contentLines.count < 2
        }
        let nonSpaceChars = contentLines.joined().count
        return contentLines.count < 2 && nonSpaceChars < 12
    }

    /// Validates synced LRC timestamps against chronological order, second range (< 60), and track duration (+15s tolerance).
    public static func hasValidTiming(_ lrc: String, durationSeconds: Int?) -> Bool {
        let parsed = SynchronizedLyrics.parse(lrc)
        guard !parsed.isEmpty else { return false }
        var prevTime = -1.0
        for line in parsed {
            if !line.time.isFinite || line.time < prevTime { return false }
            prevTime = line.time
        }
        if let durationSeconds, durationSeconds > 0 {
            let maxAllowed = Double(durationSeconds) + 15.0
            if let last = parsed.last, last.time > maxAllowed {
                return false
            }
        }
        return true
    }

    public static func plainText(fromSyncedLRC lrc: String) -> String {
        LyricsText.strippedPlainText(lrc)
    }

    public static func validate(
        _ match: LyricsMatch,
        query: LyricsQuery,
        rejectNonCJKForCJKQuery: Bool = true
    ) -> ValidatedLyrics? {
        if match.instrumental {
            return .instrumental(source: match.source)
        }

        let validSynced: String?
        if let rawSynced = match.syncedLyrics, hasValidTiming(rawSynced, durationSeconds: query.durationSeconds) {
            validSynced = rawSynced.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            validSynced = nil
        }

        let rawCandidate: String
        if let plain = match.plainLyrics, !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            rawCandidate = plain
        } else if let validSynced {
            rawCandidate = validSynced
        } else {
            return nil
        }

        let strippedPlain = LyricsText.strippedPlainText(rawCandidate)
        if LyricsText.isInstrumentalNotice(rawCandidate) || (!strippedPlain.isEmpty && LyricsText.isInstrumentalNotice(strippedPlain)) {
            return .instrumental(source: match.source)
        }

        let usablePlain: String
        if LyricsText.isReal(strippedPlain) {
            usablePlain = strippedPlain
        } else if let validSynced {
            usablePlain = LyricsText.strippedPlainText(validSynced)
        } else {
            return nil
        }

        guard LyricsText.isReal(usablePlain) else { return nil }
        guard !isTruncationBanner(usablePlain) else { return nil }
        guard passesScriptFilter(query: query, lyrics: usablePlain, rejectNonCJKForCJKQuery: rejectNonCJKForCJKQuery) else {
            return nil
        }

        if let validSynced, !passesScriptFilter(query: query, lyrics: LyricsText.strippedPlainText(validSynced), rejectNonCJKForCJKQuery: rejectNonCJKForCJKQuery) {
            return .lyrics(plainText: usablePlain, syncedLRC: nil, source: match.source)
        }

        return .lyrics(plainText: usablePlain, syncedLRC: validSynced, source: match.source)
    }
}

/// Safe atomic `.lrc` storage in `Persistent Data/Hosts/<hostID>/Lyrics/<fingerprint>.lrc`.
public enum LyricsStorage: Sendable {
    public static func lyricsDirectory(hostFolder: URL) -> URL {
        hostFolder.appendingPathComponent("Lyrics", isDirectory: true)
    }

    public static func safeFileStem(for fingerprint: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = fingerprint.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let raw = String(cleaned)
        if raw.count <= 96 && !raw.isEmpty { return raw }
        var hasher = SHA256()
        hasher.update(data: Data(fingerprint.utf8))
        return String(hasher.finalize().map { String(format: "%02x", $0) }.joined().prefix(40))
    }

    public static func lrcURL(fingerprint: String, hostFolder: URL) -> URL {
        lyricsDirectory(hostFolder: hostFolder).appendingPathComponent(safeFileStem(for: fingerprint) + ".lrc")
    }

    public static func readLRC(fingerprint: String, hostFolder: URL) -> String? {
        let url = lrcURL(fingerprint: fingerprint, hostFolder: hostFolder)
        return try? String(contentsOf: url, encoding: .utf8)
    }

    public static func writeLRC(_ lrc: String, fingerprint: String, hostFolder: URL) throws {
        let dir = lyricsDirectory(hostFolder: hostFolder)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try lrc.write(to: lrcURL(fingerprint: fingerprint, hostFolder: hostFolder), atomically: true, encoding: .utf8)
    }

    public static func deleteLRC(fingerprint: String, hostFolder: URL) {
        try? FileManager.default.removeItem(at: lrcURL(fingerprint: fingerprint, hostFolder: hostFolder))
    }
}

/// Negative cache in `Persistent Data/Hosts/<hostID>/Lyrics/negative-cache.json` (30-day TTL).
public enum LyricsNegativeCache: Sendable {
    public static let fileName = "negative-cache.json"
    public static let defaultTTLDays = 30

    public enum Status: String, Codable, Sendable {
        case notFound
        case instrumental
    }

    public struct Entry: Codable, Equatable, Sendable {
        public var key: String
        public var status: Status
        public var checkedAt: Date
        public var providersChecked: [String]

        public init(key: String, status: Status, checkedAt: Date = Date(), providersChecked: [String] = []) {
            self.key = key
            self.status = status
            self.checkedAt = checkedAt
            self.providersChecked = providersChecked
        }
    }

    public struct Document: Codable, Equatable, Sendable {
        public var version: Int = 1
        public var entries: [String: Entry] = [:]

        public init(version: Int = 1, entries: [String: Entry] = [:]) {
            self.version = version
            self.entries = entries
        }

        public mutating func pruneExpired(now: Date = Date(), ttlDays: Int = LyricsNegativeCache.defaultTTLDays) {
            let cutoff = now.addingTimeInterval(-Double(ttlDays) * 86_400)
            entries = entries.filter { $0.value.checkedAt >= cutoff }
        }
    }

    public static func cacheKey(fingerprint: String, title: String, artist: String?, album: String?) -> String {
        func norm(_ s: String?) -> String {
            (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        return "\(fingerprint)|\(norm(title))|\(norm(artist))|\(norm(album))"
    }

    public static func load(hostFolder: URL) -> Document {
        let dir = LyricsStorage.lyricsDirectory(hostFolder: hostFolder)
        return DeviceDataFolder(url: dir).read(Document.self, from: fileName) ?? Document()
    }

    public static func save(_ document: Document, hostFolder: URL) throws {
        let dir = LyricsStorage.lyricsDirectory(hostFolder: hostFolder)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var cleaned = document
        cleaned.pruneExpired()
        try DeviceDataFolder(url: dir).write(cleaned, to: fileName)
    }

    public static func freshEntry(
        in document: Document,
        key: String,
        now: Date = Date(),
        ttlDays: Int = defaultTTLDays
    ) -> Entry? {
        guard let entry = document.entries[key] else { return nil }
        let cutoff = now.addingTimeInterval(-Double(ttlDays) * 86_400)
        return entry.checkedAt >= cutoff ? entry : nil
    }
}

/// Shared politeness gate honoring per-provider `429 Retry-After` cooldowns without polling.
public actor ProviderRateLimiter {
    public static let shared = ProviderRateLimiter()
    private var cooldownUntil: [String: Date] = [:]

    public func isCoolingDown(provider: String, now: Date = Date()) -> Bool {
        guard let until = cooldownUntil[provider] else { return false }
        return until > now
    }

    public func recordRateLimit(provider: String, retryAfterSeconds: Int?, now: Date = Date()) {
        let delay = TimeInterval(max(1, min(300, retryAfterSeconds ?? 15)))
        cooldownUntil[provider] = now.addingTimeInterval(delay)
    }

    public func clearAll() {
        cooldownUntil.removeAll()
    }
}

/// Chains lyrics providers in spec order: Spotify -> Musixmatch -> LRCLIB -> YouTube Music.
public struct LyricsResolver: Sendable {
    public let providers: [any LyricsLookupProvider]
    public let rateLimiter: ProviderRateLimiter

    public init(
        providers: [any LyricsLookupProvider] = [MusixmatchProvider(), LRCLIBProvider()],
        rateLimiter: ProviderRateLimiter = .shared
    ) {
        self.providers = providers
        self.rateLimiter = rateLimiter
    }

    public enum Resolution: Equatable, Sendable {
        case matched(LyricsFilter.ValidatedLyrics)
        case notFound(providersChecked: [String])
    }

    public func resolve(query: LyricsQuery, rejectNonCJKForCJKQuery: Bool = true) async -> Resolution {
        var checked: [String] = []
        for provider in providers {
            if Task.isCancelled { break }
            if await rateLimiter.isCoolingDown(provider: provider.name) {
                continue
            }
            checked.append(provider.name)
            do {
                guard let match = try await provider.fetchLyrics(query: query) else { continue }
                guard let validated = LyricsFilter.validate(match, query: query, rejectNonCJKForCJKQuery: rejectNonCJKForCJKQuery) else {
                    continue
                }
                return .matched(validated)
            } catch let error as PluginError where error.code == .rateLimited {
                await rateLimiter.recordRateLimit(provider: provider.name, retryAfterSeconds: error.retryAfterSeconds)
            } catch {
                continue
            }
        }
        return .notFound(providersChecked: checked)
    }

    /// Canonical ordered chain placing Spotify first, Musixmatch second, LRCLIB third, YouTube Music fourth.
    public static func defaultChain(externalProviders: [any LyricsLookupProvider] = []) -> [any LyricsLookupProvider] {
        var spotify: [any LyricsLookupProvider] = []
        var musixmatchPlugin: [any LyricsLookupProvider] = []
        var youtubeMusic: [any LyricsLookupProvider] = []
        var others: [any LyricsLookupProvider] = []
        for p in externalProviders {
            let id = p.name.lowercased()
            if id.contains("spotify") { spotify.append(p) }
            else if id.contains("musixmatch") { musixmatchPlugin.append(p) }
            else if id.contains("youtube") { youtubeMusic.append(p) }
            else { others.append(p) }
        }
        return spotify
            + (musixmatchPlugin.isEmpty ? [MusixmatchProvider()] : musixmatchPlugin)
            + [LRCLIBProvider()]
            + youtubeMusic
            + others
    }
}
