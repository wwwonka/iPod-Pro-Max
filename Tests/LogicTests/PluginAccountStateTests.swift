import Foundation
import XCTest
import PluginKit
import AppLogic

final class PluginAccountStateTests: XCTestCase {
    private let setting = PluginSettingDefinition(key: "account", type: .account, fields: [
        .init(key: "username", label: "Username"),
        .init(key: "session", label: "Session", type: "secret")
    ])

    func testSuccessfulLoginClearsSecretInputAndExpiryAndRequestsNameCache() {
        var state = PluginAccountState()
        state.setField("username", value: "fixture")
        state.setField("session", value: "fixture-secret")
        state.markSessionExpired()
        state.beginSignIn()
        XCTAssertTrue(state.sessionExpired)
        XCTAssertNil(state.errorMessage)
        XCTAssertEqual(state.phase, .signingIn)
        let persistence = state.apply(.init(status: "signedIn", displayName: "Fixture"), setting: setting)
        XCTAssertEqual(persistence, .cacheDisplayName("Fixture"))
        XCTAssertEqual(state.phase, .signedIn("Fixture"))
        XCTAssertEqual(state.fields, ["username": "fixture"])
        XCTAssertFalse(state.sessionExpired)
        XCTAssertNil(state.errorMessage)
    }

    func testFailurePreservesNonsecretInputAndExpiryAndDoesNotChangeCache() {
        var state = PluginAccountState()
        state.setField("username", value: "fixture")
        state.setField("session", value: "fixture-secret")
        state.markSessionExpired()
        XCTAssertEqual(state.apply(.init(status: "error"), setting: setting), .unchanged)
        XCTAssertEqual(state.phase, .signedOut)
        XCTAssertEqual(state.fields, ["username": "fixture"])
        XCTAssertEqual(state.errorMessage, "Sign in failed.")
        XCTAssertTrue(state.sessionExpired)
        state.setField("session", value: "fixture-secret")
        state.fail(message: "Fixture failure", setting: setting)
        XCTAssertEqual(state.errorMessage, "Fixture failure")
        XCTAssertNil(state.fields["session"])
    }

    func testSignedOutResultClearsCacheButKeepsInputAndMessage() {
        var state = PluginAccountState()
        state.setField("session", value: "fixture-secret")
        state.markSessionExpired()
        XCTAssertEqual(state.apply(.init(status: "signedOut", message: "Fixture message"), setting: setting), .cacheDisplayName(nil))
        XCTAssertEqual(state.errorMessage, "Fixture message")
        XCTAssertFalse(state.sessionExpired)
        XCTAssertEqual(state.fields["session"], "fixture-secret")
    }

    func testCachedNamesBrowserWaitCancellationAndSignOutKeepExistingSemantics() throws {
        var state = PluginAccountState()
        state.restoreCachedName("Cached Fixture")
        state.restoreCachedName("Different Fixture")
        XCTAssertEqual(state.phase, .signedIn("Cached Fixture"))
        let url = try XCTUnwrap(URL(string: "https://example.invalid/sign-in"))
        state.waitForBrowser(url, openFailed: true)
        XCTAssertEqual(state.phase, .waitingForBrowser(url, openFailed: true))
        state.markSessionExpired()
        XCTAssertEqual(state.errorMessage, "Session expired — sign in again.")
        state.cancelSignIn()
        XCTAssertEqual(state.phase, .signedOut)
        XCTAssertTrue(state.sessionExpired)
        XCTAssertNotNil(state.errorMessage)
        state.signOut()
        XCTAssertTrue(state.sessionExpired)
        XCTAssertNil(state.errorMessage)
        state.signOut(clearExpiry: true)
        XCTAssertFalse(state.sessionExpired)
        state.setMode("account")
        XCTAssertEqual(state.mode, "account")
        XCTAssertEqual(state.apply(.init(status: "signedIn"), setting: setting), .cacheDisplayName("Account"))
    }
}
