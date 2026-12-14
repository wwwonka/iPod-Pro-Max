import Foundation
import PluginKit

/// User-facing failure notices and verification prompts for upstream subscription operations.
public enum SubscriptionFailureMessages {
    /// Alert and inline notice shown when YouTube Music rejects a custom playlist thumbnail
    /// because the account needs phone verification.
    public struct CoverVerificationNotice: Sendable, Equatable {
        public private(set) var lastError: String
        public private(set) var alertMessage: String
        public private(set) var helpURL: URL
    }

    /// Formats a failure detail string with `prefix`, preserving self-explanatory ownership errors
    /// intact and returning `prefix` alone when `detail` is blank.
    public static func noticeMessage(_ detail: String, prefix: String) -> String {
        let trimmed = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.localizedCaseInsensitiveContains("only playlists") && trimmed.localizedCaseInsensitiveContains("own") {
            return trimmed
        }
        if trimmed.isEmpty {
            return prefix
        }
        return "\(prefix) — \(trimmed)"
    }

    public static func missingRuntimeMessage(prefix: String, pluginID: String) -> String {
        "\(prefix) (plug-in '\(pluginID)' is not running)."
    }

    public static func mutationFailureMessage(
        for error: Error,
        prefix: String,
        serviceName: String,
        unauthAction: String
    ) -> String {
        if let err = error as? PluginError {
            if err.code == .unauthorized {
                return "\(prefix). Sign in to \(serviceName) in Settings › Accounts to \(unauthAction) — only playlists that you own can be modified on \(serviceName)."
            }
            return noticeMessage(err.message, prefix: prefix)
        }
        return noticeMessage(error.localizedDescription, prefix: prefix)
    }

    public static func addMissingRuntimeMessage(pluginID: String, serviceName: String) -> String {
        "Cannot add tracks upstream — plug-in '\(pluginID)' is not running. Only playlists that you own can be modified on \(serviceName)."
    }

    public static func addFailureMessage(for error: Error, serviceName: String) -> String {
        if let err = error as? PluginError {
            if err.code == .unauthorized {
                return "Sign in to \(serviceName) in Settings › Accounts to add songs — only playlists that you own can be modified on \(serviceName)."
            }
            return noticeMessage(err.message, prefix: "Couldn't add song(s) to \(serviceName)")
        }
        return noticeMessage(error.localizedDescription, prefix: "Couldn't add song(s) to \(serviceName)")
    }

    public static func coverVerificationNotice(pluginID: String, error: Error) -> CoverVerificationNotice? {
        let msg = error.localizedDescription
        guard pluginID == "youtube-music",
              msg.localizedCaseInsensitiveContains("phone")
              || msg.localizedCaseInsensitiveContains("verify") else {
            return nil
        }
        return CoverVerificationNotice(
            lastError: "YouTube requires verifying your phone number before custom playlist covers can be set.",
            alertMessage: "YouTube Phone Verification Required\n\nYouTube requires verifying your phone number before adding custom playlist thumbnails.\n\nConfirm your number on YouTube first (youtube.com/verify or directly inside YouTube Music), then try changing the cover again.",
            helpURL: URL(string: "https://www.youtube.com/verify")!
        )
    }

    public static func syncFetchFailureMessage(for error: PluginError, serviceName: String) -> String {
        switch error.code {
        case .unauthorized:
            return "Sign in to \(serviceName) again in Settings › Accounts"
        case .network:
            return "Offline or couldn't reach \(serviceName)"
        case .rateLimited:
            if let retry = error.retryAfterSeconds {
                return "\(serviceName) rate-limited requests — try again in \(retry)s"
            }
            return "\(serviceName) temporarily rate-limited requests"
        default:
            return error.message
        }
    }
}
