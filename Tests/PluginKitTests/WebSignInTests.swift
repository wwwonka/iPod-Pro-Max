import XCTest
import PluginKit

final class WebSignInTests: XCTestCase {
    @MainActor
    func testInteractiveSeedingRestorationCancellationAndSignOutThroughProtocol() async throws {
        let fake = FakeWebSignIn()
        let signIn: any WebSignIn = fake
        XCTAssertEqual(signIn.savedSecretKeys, ["session"])
        let interactive = try await signIn.interactiveLoginFields()
        XCTAssertEqual(interactive, ["session": "fixture"])
        let shouldRefresh = await signIn.seedLoginFields(["session": "saved-fixture"])
        XCTAssertTrue(shouldRefresh)
        XCTAssertEqual(signIn.restoredLoginFields(savedSecrets: ["session": "saved-fixture", "unrelated": "ignored"]), ["session": "saved-fixture"])
        signIn.cancelInteractiveSignIn()
        do {
            _ = try await signIn.interactiveLoginFields()
            XCTFail("A cancelled sign-in must throw")
        } catch is CancellationError {} catch { XCTFail("Unexpected error: \(error)") }
        await signIn.signOut()
        XCTAssertEqual(fake.events, ["interactive", "seed", "cancel", "interactive", "signOut"])
        XCTAssertNil(fake.seeded)
        XCTAssertTrue(signIn.needsAccountNameResolution(nil))
    }

    @MainActor
    func testRefreshCommitsOnlyAuthenticatedFieldsAndReportsExpiry() async {
        let fake = FakeWebSignIn()
        let signIn: any WebSignIn = fake
        var logins: [[String: String]] = []
        var expiries = 0
        for result in [WebSignInRefresh.authenticated(["session": "renewed-fixture"]), .expired, .unavailable] {
            fake.result = result
            let completed = await WebSignInFlow.refresh(signIn, savedSecrets: ["session": "saved-fixture"], preferredPlaylistID: "playlist-fixture", login: {
                logins.append($0)
                return true
            }, expired: { expiries += 1 })
            XCTAssertEqual(completed, result == .authenticated(["session": "renewed-fixture"]))
        }
        XCTAssertEqual(logins, [["session": "renewed-fixture"]])
        XCTAssertEqual(expiries, 1)
        XCTAssertEqual(fake.receivedSecrets, ["session": "saved-fixture"])
        XCTAssertEqual(fake.preferredPlaylistID, "playlist-fixture")
        fake.result = .authenticated([:])
        let rejected = await WebSignInFlow.refresh(signIn, savedSecrets: [:], preferredPlaylistID: nil, login: { _ in false }, expired: { XCTFail("Not expired") })
        XCTAssertFalse(rejected)
    }

    @MainActor
    func testMissingCookieSeedsBeforeRefreshAndDoesNotRetryFailure() async {
        for retry in [false, true] {
            var events: [String] = []
            let result = await WebSessionRenewal.renew(savedCookie: "fixture", retrySavedCookieAfterLiveFailure: retry, hasLiveCookies: { events.append("read"); return false }, seed: { _ in events.append("seed") }, refresh: { events.append("refresh"); return .expired })
            XCTAssertEqual(result, .expired)
            XCTAssertEqual(events, ["read", "seed", "refresh"])
        }
    }

    @MainActor
    func testLiveCookieFailureRetriesSavedCookieOnlyWhenRequested() async {
        for retry in [false, true] {
            var events: [String] = []
            var attempts = 0
            let result = await WebSessionRenewal.renew(savedCookie: "fixture", retrySavedCookieAfterLiveFailure: retry, hasLiveCookies: { events.append("read"); return true }, seed: { _ in events.append("seed") }, refresh: {
                events.append("refresh"); attempts += 1
                return attempts == 1 ? .expired : .authenticated(["session": "renewed-fixture"])
            })
            XCTAssertEqual(result, retry ? .authenticated(["session": "renewed-fixture"]) : .expired)
            XCTAssertEqual(events, retry ? ["read", "refresh", "seed", "refresh"] : ["read", "refresh"])
        }
    }

    @MainActor
    func testLiveCookieSuccessAndMissingSavedCookieNeverSeed() async {
        for saved in [nil, "", "fixture"] as [String?] {
            let result = await WebSessionRenewal.renew(savedCookie: saved, retrySavedCookieAfterLiveFailure: true, hasLiveCookies: { true }, seed: { _ in XCTFail("Must not seed") }, refresh: { .authenticated([:]) })
            XCTAssertEqual(result, .authenticated([:]))
        }
        let result = await WebSessionRenewal.renew(savedCookie: nil, retrySavedCookieAfterLiveFailure: true, hasLiveCookies: { true }, seed: { _ in XCTFail("No saved cookie") }, refresh: { .unavailable })
        XCTAssertEqual(result, .unavailable)
    }
}

@MainActor
private final class FakeWebSignIn: WebSignIn {
    let savedSecretKeys = ["session"]
    var result: WebSignInRefresh = .unavailable
    var events: [String] = []
    var seeded: [String: String]?
    var receivedSecrets: [String: String]?
    var preferredPlaylistID: String?
    var cancelled = false

    func restoredLoginFields(savedSecrets: [String: String]) -> [String: String] {
        savedSecrets.filter { savedSecretKeys.contains($0.key) }
    }
    func needsAccountNameResolution(_ raw: String?) -> Bool { raw == nil }
    func interactiveLoginFields() async throws -> [String: String] {
        events.append("interactive")
        if cancelled { throw CancellationError() }
        return ["session": "fixture"]
    }
    func seedLoginFields(_ fields: [String: String]) async -> Bool {
        events.append("seed"); seeded = fields; return true
    }
    func refreshedLoginFields(savedSecrets: [String: String], preferredPlaylistID: String?) async -> WebSignInRefresh {
        receivedSecrets = savedSecrets; self.preferredPlaylistID = preferredPlaylistID; return result
    }
    func cancelInteractiveSignIn() { events.append("cancel"); cancelled = true }
    func signOut() async { events.append("signOut"); seeded = nil }
}
