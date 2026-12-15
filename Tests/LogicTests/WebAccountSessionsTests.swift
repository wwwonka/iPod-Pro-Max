import AppLogic
import Foundation
import XCTest

final class WebAccountSessionsTests: XCTestCase {
    func testSpotifyHeaderRequiresSessionCookieBeforeBecomingAuthenticated() {
        var capture = SpotifyWebSessionCapture()
        capture.record(message: ["kind": "headerToken", "accessToken": "fixture-access"], hasSessionCookie: false)
        XCTAssertNil(capture.authenticatedAccessToken)
        capture.confirmSessionCookie()
        XCTAssertEqual(capture.authenticatedAccessToken, "fixture-access")

        var silent = SpotifyWebSessionCapture()
        silent.record(message: ["kind": "headerToken", "accessToken": "fixture-access"], hasSessionCookie: true)
        XCTAssertEqual(silent.authenticatedAccessToken, "fixture-access")
    }

    func testSpotifyPageAndObserverEventsKeepTheLatestAccountFields() {
        var capture = SpotifyWebSessionCapture()
        capture.recordPage(accessToken: "fixture-access", expiresAtMs: 42, isAnonymous: false, username: "Page name")
        capture.record(message: ["kind": "apiToken", "accessToken": "fixture-anonymous"], hasSessionCookie: false)
        capture.record(message: ["kind": "username", "username": "  Fixture  "], hasSessionCookie: false)
        capture.record(message: ["kind": "clientToken", "clientToken": "fixture-client"], hasSessionCookie: false)
        capture.record(message: ["kind": "queryHash", "operationName": "libraryV3", "sha256Hash": "fixture-hash"],
                       hasSessionCookie: false)
        XCTAssertTrue(capture.hasLibraryHash)
        let fields = capture.session(cookie: "fixture-cookie", accessToken: capture.authenticatedAccessToken ?? "").loginFields
        XCTAssertEqual(fields["accessToken"], "fixture-access")
        XCTAssertEqual(fields["expiresAtMs"], "42")
        XCTAssertEqual(fields["displayName"], "Fixture")
        XCTAssertEqual(fields["clientToken"], "fixture-client")
    }

    func testSpotifySeparatesSavedAndTransientFields() throws {
        let account = SpotifyWebAuthSession(
            spDC: "fixture-cookie", accessToken: "fixture-access", clientToken: "fixture-client",
            expiresAtMs: 42, displayName: "", pathfinderHashes: ["libraryV3": "fixture-hash"]
        )
        let fields = account.loginFields
        XCTAssertEqual(fields["sp_dc"], "fixture-cookie")
        XCTAssertEqual(fields["accessToken"], "fixture-access")
        XCTAssertEqual(fields["clientToken"], "fixture-client")
        XCTAssertEqual(fields["expiresAtMs"], "42")
        XCTAssertNil(fields["displayName"])
        let hashes = try XCTUnwrap(fields["pathfinderHashesJSON"])
        XCTAssertEqual(try JSONDecoder().decode([String: String].self, from: Data(hashes.utf8)),
                       ["libraryV3": "fixture-hash"])
    }

    func testYouTubeFieldsOmitEmptyValues() {
        let account = YouTubeMusicWebAuthSession(
            cookieHeader: "SAPISID=fixture", displayName: "Fixture", authUser: "", delegatedSessionID: "fixture-delegation"
        )
        XCTAssertEqual(account.loginFields, [
            "cookie": "SAPISID=fixture", "displayName": "Fixture", "delegatedSessionID": "fixture-delegation",
        ])
    }

    func testBrowserSessionPayloadRequiresServiceAuthentication() {
        XCTAssertNil(BrowserCookieService.spotify.payload(from: ["other": "fixture"]))
        XCTAssertNil(BrowserCookieService.youtubeMusic.payload(from: ["SAPISID": "", "other": "fixture"]))
        XCTAssertEqual(BrowserCookieService.spotify.payload(from: ["sp_dc": "fixture"]), "fixture")
        XCTAssertEqual(BrowserCookieService.youtubeMusic.payload(from: [
            "other": "fixture", "SAPISID": "fixture-auth", "empty": "",
        ]), "SAPISID=fixture-auth; other=fixture")
    }
}
