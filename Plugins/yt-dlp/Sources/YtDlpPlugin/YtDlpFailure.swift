import Foundation
import PluginKit

/// Maps yt-dlp process output to user-facing `PluginError` values and concise diagnostics.
enum YtDlpFailure {
    static func classify(
        stdout: String,
        stderr: String,
        usesAccount: Bool,
        defaultMessage: String,
        onNeedsUpdate: (@Sendable () -> Void)? = nil
    ) -> PluginError {
        let lower = (stderr + "\n" + stdout).lowercased()

        if lower.contains("sign in to confirm") || lower.contains("not a bot") || lower.contains("http error 429") {
            return PluginError(
                code: .rateLimited,
                message: usesAccount
                    ? "YouTube is limiting your Google Account. Try again in an hour."
                    : "YouTube is limiting downloads without an account. Try again in an hour, or turn on \u{201C}Download with my Google Account\u{201D} in Settings."
            )
        }

        // What an old yt-dlp says once YouTube changed its player.
        if lower.contains("requested format is not available") || lower.contains("unable to extract") || lower.contains("signature extraction failed") || lower.contains("nsig extraction failed") {
            onNeedsUpdate?()
            return PluginError(code: .apiChanged, message: "YouTube changed and yt-dlp can't read it yet. It updates by itself; try again later.")
        }

        if lower.contains("http error 403") {
            return PluginError(code: .network, message: "HTTP 403 Forbidden from YouTube.")
        }

        if lower.contains("video unavailable") || lower.contains("private video") || lower.contains("removed by the uploader") {
            return PluginError(code: .notFound, message: "Video is unavailable on YouTube.")
        }

        let concise = conciseMessage(from: stderr, fallback: stdout)
        return PluginError(code: .network, message: concise.isEmpty ? defaultMessage : concise)
    }

    static func conciseMessage(from primary: String, fallback: String) -> String {
        let lines = (primary + "\n" + fallback)
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if let errLine = lines.last(where: { $0.hasPrefix("ERROR:") }) {
            return errLine.replacingOccurrences(of: "ERROR:", with: "").trimmingCharacters(in: .whitespaces)
        }
        return lines.last ?? "Unknown error"
    }
}
