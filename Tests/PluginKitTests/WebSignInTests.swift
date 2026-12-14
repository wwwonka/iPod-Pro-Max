import XCTest
import PluginKit

final class WebSignInTests: XCTestCase {
    @MainActor
    func testInteractiveSeedingRestorationCancellationAndSignOutThroughProtocol() async throws {
        let fake = FakeWebSignIn()
        let signIn: any WebSignIn = fake
        XCTAssertEqual(signIn.fieldPolicy.savedSecretKeys, ["session"])
        let interactive = try await signIn.interactiveLoginFields()
        XCTAssertEqual(interactive, ["session": "fixture"])
        let shouldRefresh = await signIn.seedLoginFields(["session": "saved-fixture"])
        XCTAssertTrue(shouldRefresh)
        XCTAssertEqual(signIn.fieldPolicy.restoredLoginFields { ["session": "saved-fixture", "unrelated": "ignored"][$0] }, ["session": "saved-fixture"])
        signIn.cancelInteractiveSignIn()
        do {
            _ = try await signIn.interactiveLoginFields()
            XCTFail("A cancelled sign-in must throw")
        } catch is CancellationError {} catch { XCTFail("Unexpected error: \(error)") }
        await signIn.signOut()
        XCTAssertEqual(fake.events, ["interactive", "seed", "cancel", "interactive", "signOut"])
        XCTAssertNil(fake.seeded)
        XCTAssertTrue(signIn.fieldPolicy.needsAccountNameResolution(nil))
    }

    @MainActor
    func testRefreshCommitsOnlyAuthenticatedFieldsAndReportsExpiry() async {
        let fake = FakeWebSignIn()
        let signIn: any WebSignIn = fake
        var logins: [[String: String]] = []
        var expiries = 0
        for result in [WebSignInRefresh.authenticated(["session": "renewed-fixture"]), .expired, .unavailable] {
            fake.result = result
            let completed = await WebSignInFlow.refresh(signIn, savedSecret: { ["session": "saved-fixture"][$0] }, preferredPlaylistID: "playlist-fixture", login: {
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
        let rejected = await WebSignInFlow.refresh(signIn, savedSecret: { _ in nil }, preferredPlaylistID: nil, login: { _ in false }, expired: { XCTFail("Not expired") })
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

    func testRestorationReadsPrimaryThenOnlyRequiredSavedFields() {
        let policy = WebSignInFields(sessionKey: "session", savedSecretKeys: ["session", "name", "client"], placeholderNames: [])
        var reads: [String] = []
        let missing = policy.restoredLoginFields { reads.append($0); return nil }
        XCTAssertTrue(missing.isEmpty)
        XCTAssertEqual(reads, ["session"])
        reads = []
        let fields = policy.restoredLoginFields { key in
            reads.append(key)
            return ["session": "fixture", "name": "Fixture", "unrelated": "ignored"][key]
        }
        XCTAssertEqual(reads, ["session", "name", "client"])
        XCTAssertEqual(fields, ["session": "fixture", "name": "Fixture"])
    }

    func testNameResolutionPreservesPlaceholdersAndOptionalOpaqueHandleRule() {
        let policy = WebSignInFields(sessionKey: "session", savedSecretKeys: [], transientAccountKeys: ["token"], placeholderNames: ["Account", "Service Web"], resolvesOpaqueNames: true)
        for name in [nil, "", "  ", "  Account ", "Service Web", "abcdef1234567890123456"] as [String?] {
            XCTAssertTrue(policy.needsAccountNameResolution(name))
        }
        for name in ["Fixture", "Abcdef1234567890123456", "abcdef1234567890123", "abcd-1234567890123456"] {
            XCTAssertFalse(policy.needsAccountNameResolution(name))
        }
        let noOpaqueNames = WebSignInFields(sessionKey: "session", savedSecretKeys: [], placeholderNames: ["Account"])
        XCTAssertFalse(noOpaqueNames.needsAccountNameResolution("abcdef1234567890123456"))
        XCTAssertEqual(policy.transientAccountKeys, ["token"])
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
    let fieldPolicy = WebSignInFields(sessionKey: "session", savedSecretKeys: ["session"], placeholderNames: ["Account"])
    var result: WebSignInRefresh = .unavailable
    var events: [String] = []
    var seeded: [String: String]?
    var receivedSecrets: [String: String]?
    var preferredPlaylistID: String?
    var cancelled = false

    func interactiveLoginFields() async throws -> [String: String] {
        events.append("interactive")
        if cancelled { throw CancellationError() }
        return ["session": "fixture"]
    }
    func seedLoginFields(_ fields: [String: String]) async -> Bool {
        events.append("seed"); seeded = fields; return true
    }
    func refreshedLoginFields(savedSecret: (String) -> String?, preferredPlaylistID: String?) async -> WebSignInRefresh {
        receivedSecrets = ["session": savedSecret("session") ?? ""]; self.preferredPlaylistID = preferredPlaylistID; return result
    }
    func cancelInteractiveSignIn() { events.append("cancel"); cancelled = true }
    func signOut() async { events.append("signOut"); seeded = nil }
}
