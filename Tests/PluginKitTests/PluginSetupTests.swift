import Foundation
import XCTest
@testable import PluginKit

final class PluginSetupTests: XCTestCase {
    private let fixtureURL = URL(fileURLWithPath: "/tmp/plugin-setup-fixture")

    private func plugin(id: String = "example", version: String = "2.0", unpacked: Bool = false, author: String? = nil) -> DiscoveredPlugin {
        DiscoveredPlugin(id: id, name: "Example Plug-in", version: version, isUnpacked: unpacked,
                         rootURL: fixtureURL,
                         manifest: PluginManifest(id: id, name: "Example Plug-in", version: version, description: "Fixture", author: author, serviceName: "Example Service", roles: ["playlistSource"], executable: [:]),
                         executableURL: nil, badgeSVG: nil, badgeError: nil, warnings: [], availability: .available)
    }

    private func package(version: String) -> VerifiedPluginPackage {
        VerifiedPluginPackage(validatedManifest: .init(manifest: PluginManifest(id: "example", name: "Example", version: version, description: "Fixture", roles: ["playlistSource"], executable: [:]), warnings: [], executableRelativePath: nil), entries: [], totalUncompressedSize: 0)
    }

    func testInstallReviewSelectsInstalledCopyAndDetectsDowngradeAndUnpackedOverride() {
        let installed = [plugin(unpacked: true), plugin(), plugin(id: "other")]
        let review = PluginSetup.reviewInstall(fileURL: fixtureURL, verification: .success(package(version: "1.0")), installedPlugins: installed, isInUse: true)
        XCTAssertEqual(review.fileURL, fixtureURL)
        XCTAssertEqual(review.verified?.manifest.version, "1.0")
        XCTAssertEqual(review.existingInstalled?.id, "example")
        XCTAssertFalse(review.existingInstalled?.isUnpacked ?? true)
        XCTAssertTrue(review.isDowngrade)
        XCTAssertTrue(review.isOverriddenByUnpacked)
        XCTAssertTrue(review.isInUse)
        XCTAssertNil(review.verificationError)
    }

    func testNewOrUpdatedInstallAndVerificationFailureHaveNoFalseWarnings() {
        let new = PluginSetup.reviewInstall(fileURL: fixtureURL, verification: .success(package(version: "3.0")), installedPlugins: [], isInUse: false)
        XCTAssertNil(new.existingInstalled)
        XCTAssertFalse(new.isDowngrade)
        XCTAssertFalse(new.isOverriddenByUnpacked)
        let update = PluginSetup.reviewInstall(fileURL: fixtureURL, verification: .success(package(version: "3.0")), installedPlugins: [plugin()], isInUse: false)
        XCTAssertFalse(update.isDowngrade)
        let error = NSError(domain: "Fixture", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid fixture"])
        let failed = PluginSetup.reviewInstall(fileURL: fixtureURL, verification: .failure(error), installedPlugins: [plugin()], isInUse: true)
        XCTAssertEqual(failed.verificationError, "Invalid fixture")
        XCTAssertNil(failed.verified)
        XCTAssertNil(failed.existingInstalled)
        XCTAssertFalse(failed.isInUse)
    }

    func testConsentPromptUsesManifestAccountTextWithoutChangingFormatting() throws {
        let account = DiscoveredAccount(id: "example", name: "Example Account", method: .browser, sections: [.music], serviceNames: ["Example Service"], hosts: ["example.invalid"], primaryPluginID: "example", hasCommunityPlugin: true)
        XCTAssertNil(PluginSetup.consentPrompt(account: account, pending: []))
        let prompt = try XCTUnwrap(PluginSetup.consentPrompt(account: account, pending: [(plugin(author: "  Fixture Author  "), .scraping)]))
        XCTAssertEqual(prompt.title, "Connect Example Account?")
        XCTAssertEqual(prompt.message, "Example Service reads data from Example Service without an official API. It may stop working at any time, and may go against the service's terms of use.\n\nSections: Music\n\nAuthor: Fixture Author (Unverified community plug-in)\n\nDomains: example.invalid")
    }

    func testConsentUsesBuiltInUnknownAuthorAndFallbackPluginName() throws {
        let account = DiscoveredAccount(id: "example", name: "Example Account", method: .browser, primaryPluginID: "example")
        let prompt = try XCTUnwrap(PluginSetup.consentPrompt(account: account, pending: [(plugin(), .p2p)]))
        XCTAssertTrue(prompt.message.hasPrefix("Example Plug-in downloads from and shares with other users on a public network."))
        XCTAssertTrue(prompt.message.hasSuffix("Author: Unknown (Built-in)"))
        XCTAssertFalse(prompt.message.contains("Sections:"))
        XCTAssertFalse(prompt.message.contains("Domains:"))
    }

    func testResolverMoveRejectsInvalidRowsAndKeepsOtherResolversInOrder() {
        let order = ["first", "second", "third"]
        XCTAssertEqual(PluginSetup.movedResolverOrder(order, from: 0, to: 2), ["second", "third", "first"])
        XCTAssertEqual(PluginSetup.movedResolverOrder(order, from: 2, to: 0), ["third", "first", "second"])
        for (from, to) in [(-1, 0), (0, -1), (3, 0), (0, 3), (1, 1)] {
            XCTAssertNil(PluginSetup.movedResolverOrder(order, from: from, to: to))
        }
        XCTAssertNil(PluginSetup.movedResolverOrder([], from: 0, to: 0))
    }
}
