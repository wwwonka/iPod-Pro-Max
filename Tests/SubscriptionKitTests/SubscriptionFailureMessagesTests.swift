import Foundation
import PluginKit
import SubscriptionKit
import XCTest

final class SubscriptionFailureMessagesTests: XCTestCase {
    func testNoticeMessageHandlesEmptyOwnershipAndDetail() {
        XCTAssertEqual(
            SubscriptionFailureMessages.noticeMessage("   ", prefix: "Removed locally"),
            "Removed locally"
        )
        XCTAssertEqual(
            SubscriptionFailureMessages.noticeMessage("timeout", prefix: "Removed locally"),
            "Removed locally — timeout"
        )
        XCTAssertEqual(
            SubscriptionFailureMessages.noticeMessage(
                "Only playlists you own can be edited on Spotify.",
                prefix: "Renamed locally"
            ),
            "Only playlists you own can be edited on Spotify."
        )
    }

    func testMutationAndAddFailureMessagesFormatUnauthorizedAndPluginErrors() {
        XCTAssertEqual(
            SubscriptionFailureMessages.missingRuntimeMessage(prefix: "Renamed locally", pluginID: "spotify"),
            "Renamed locally (plug-in 'spotify' is not running)."
        )

        let unauth = PluginError(code: .unauthorized, message: "token expired")
        XCTAssertEqual(
            SubscriptionFailureMessages.mutationFailureMessage(
                for: unauth,
                prefix: "Order changed manually (local only)",
                serviceName: "Spotify",
                unauthAction: "reorder tracks"
            ),
            "Order changed manually (local only). Sign in to Spotify in Settings › Accounts to reorder tracks — only playlists that you own can be modified on Spotify."
        )

        let network = PluginError(code: .network, message: "connection lost")
        XCTAssertEqual(
            SubscriptionFailureMessages.mutationFailureMessage(
                for: network,
                prefix: "Cover updated locally",
                serviceName: "Spotify",
                unauthAction: "update covers"
            ),
            "Cover updated locally — connection lost"
        )

        XCTAssertEqual(
            SubscriptionFailureMessages.addMissingRuntimeMessage(pluginID: "spotify", serviceName: "Spotify"),
            "Cannot add tracks upstream — plug-in 'spotify' is not running. Only playlists that you own can be modified on Spotify."
        )
        XCTAssertEqual(
            SubscriptionFailureMessages.addFailureMessage(for: unauth, serviceName: "Spotify"),
            "Sign in to Spotify in Settings › Accounts to add songs — only playlists that you own can be modified on Spotify."
        )
        XCTAssertEqual(
            SubscriptionFailureMessages.addFailureMessage(for: network, serviceName: "Spotify"),
            "Couldn't add song(s) to Spotify — connection lost"
        )
    }

    func testCoverVerificationNoticeMatchesOnlyYouTubePhoneOrVerifyErrors() throws {
        let phoneErr = PluginError(code: .unsupported, message: "Please verify your PHONE number first")
        let verifyErr = PluginError(code: .unsupported, message: "Feature requires verify step")
        let otherErr = PluginError(code: .network, message: "Upload timed out")

        XCTAssertNil(SubscriptionFailureMessages.coverVerificationNotice(pluginID: "spotify", error: phoneErr))
        XCTAssertNil(SubscriptionFailureMessages.coverVerificationNotice(pluginID: "youtube-music", error: otherErr))

        let notice1 = try XCTUnwrap(SubscriptionFailureMessages.coverVerificationNotice(pluginID: "youtube-music", error: phoneErr))
        let notice2 = try XCTUnwrap(SubscriptionFailureMessages.coverVerificationNotice(pluginID: "youtube-music", error: verifyErr))
        XCTAssertEqual(notice1, notice2)
        XCTAssertEqual(notice1.helpURL, URL(string: "https://www.youtube.com/verify")!)
        XCTAssertTrue(notice1.lastError.contains("phone number"))
    }

    func testSyncFetchFailureMessageFormatsCodes() {
        XCTAssertEqual(
            SubscriptionFailureMessages.syncFetchFailureMessage(
                for: PluginError(code: .unauthorized, message: "401"),
                serviceName: "Spotify"
            ),
            "Sign in to Spotify again in Settings › Accounts"
        )
        XCTAssertEqual(
            SubscriptionFailureMessages.syncFetchFailureMessage(
                for: PluginError(code: .network, message: "offline"),
                serviceName: "YouTube Music"
            ),
            "Offline or couldn't reach YouTube Music"
        )
        XCTAssertEqual(
            SubscriptionFailureMessages.syncFetchFailureMessage(
                for: PluginError(code: .rateLimited, message: "429", retryAfterSeconds: 30),
                serviceName: "Spotify"
            ),
            "Spotify rate-limited requests — try again in 30s"
        )
        XCTAssertEqual(
            SubscriptionFailureMessages.syncFetchFailureMessage(
                for: PluginError(code: .rateLimited, message: "429"),
                serviceName: "Spotify"
            ),
            "Spotify temporarily rate-limited requests"
        )
        XCTAssertEqual(
            SubscriptionFailureMessages.syncFetchFailureMessage(
                for: PluginError(code: .unsupported, message: "Private playlist"),
                serviceName: "Spotify"
            ),
            "Private playlist"
        )
    }
}
