import Foundation
import PluginKit

/// How yt-dlp reaches YouTube: as a guest or, when the user allows it, as their Google account.
/// YouTube lets an account fetch far more songs an hour, but may suspend one that goes too fast, so
/// either way songs are spaced out to stay under its limits.
struct YouTubeAccess {
    /// The account's session, as a `Cookie` header. Nil for a guest.
    private let cookie: String?
    /// When the songs already started would be over, had they been evenly spaced.
    private var paidUntil = Date.distantPast

    init(settings: [String: JSONValue] = [:]) {
        let cookie = settings[PluginContract.borrowedAccountKey]?.objectValue?["cookie"]?.stringValue ?? ""
        self.cookie = cookie.isEmpty ? nil : cookie
    }

    var usesAccount: Bool { cookie != nil }

    /// The same pace as `other`, reached in another way.
    func keepingPace(of other: YouTubeAccess) -> YouTubeAccess {
        var access = self
        access.paidUntil = other.paidUntil
        return access
    }

    // MARK: Pace

    /// Songs that may start at once, such as an album, before the others wait for their turn.
    static let burst = 12
    /// YouTube allows about 300 songs an hour to a guest, 2,000 to an account.
    private var secondsPerSong: TimeInterval { usesAccount ? 5 : 12 }

    /// Takes the next turn to download, and says how long to wait for it.
    mutating func nextTurn(now: Date = Date()) -> TimeInterval {
        paidUntil = max(paidUntil, now).addingTimeInterval(secondsPerSong)
        return max(0, paidUntil.timeIntervalSince(now) - secondsPerSong * TimeInterval(Self.burst))
    }

    // MARK: Session

    /// Runs `work` with the arguments that sign yt-dlp in. The session is only ever written to a file
    /// this user alone can read, gone as soon as yt-dlp is done.
    func signedIn<Result>(in folder: String?, _ work: ([String]) async throws -> Result) async throws -> Result {
        guard let cookie, let folder else { return try await work([]) }
        let file = URL(fileURLWithPath: folder, isDirectory: true).appendingPathComponent(Self.filePrefix + UUID().uuidString)
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        guard FileManager.default.createFile(atPath: file.path, contents: Data(Self.cookieFile(cookie).utf8),
                                             attributes: [.posixPermissions: 0o600]) else {
            throw PluginError(code: .internal, message: "Couldn't prepare the Google Account for yt-dlp.")
        }
        defer { try? FileManager.default.removeItem(at: file) }
        return try await work(["--cookies", file.path])
    }

    /// Removes the files a plug-in stopped in the middle of a download left behind.
    static func removeLeftovers(in folder: String) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where name.hasPrefix(filePrefix) {
            try? FileManager.default.removeItem(atPath: folder + "/" + name)
        }
    }

    private static let filePrefix = "youtube-session-"

    /// A `Cookie` header in the Netscape format yt-dlp reads.
    static func cookieFile(_ header: String) -> String {
        let lines = header.split(separator: ";").compactMap { pair -> String? in
            let parts = pair.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, !parts[0].isEmpty, !pair.contains(where: { $0 == "\t" || $0.isNewline }) else { return nil }
            return [".youtube.com", "TRUE", "/", "TRUE", "0", String(parts[0]), String(parts[1])].joined(separator: "\t")
        }
        return (["# Netscape HTTP Cookie File"] + lines).joined(separator: "\n") + "\n"
    }
}
