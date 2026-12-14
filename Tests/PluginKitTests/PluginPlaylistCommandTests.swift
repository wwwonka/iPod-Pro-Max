import Foundation
import XCTest
import PluginKit

final class PluginPlaylistCommandTests: XCTestCase {
    private var repository: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    func testShippedManifestCommandsKeepExistingTitlesAndOrder() throws {
        let folders = ["YouTubeMusic", "Soulseek", "Spotify", "yt-dlp"]
        let manifests = try folders.map {
            try ManifestValidator.loadAndValidate(from: repository.appendingPathComponent("Plugins/\($0)/plugin.json"), platform: .macos).manifest
        }
        let commands = PluginPlaylistCommand.commands(manifests: manifests)
        XCTAssertEqual(commands.map(\.pluginID), ["spotify", "youtube-music"])
        XCTAssertEqual(commands.map(\.title), ["New Spotify Playlist…", "New YouTube Music Playlist…"])
        XCTAssertEqual(commands.map(\.serviceName), ["Spotify", "YouTube Music"])
        XCTAssertTrue(manifests.filter(\.canEditPlaylistDescriptions).count == 2)
        let notice = try XCTUnwrap(manifests.first { $0.id == "youtube-music" }?.playlistFeatures?.artworkVerificationNotice)
        XCTAssertTrue(notice.matches(errorMessage: "Please VERIFY this account"))
        XCTAssertTrue(notice.matches(errorMessage: "Phone number is required"))
        XCTAssertFalse(notice.matches(errorMessage: "Network unavailable"))
        XCTAssertEqual(notice.actionLabel, "Verify on YouTube…")
        XCTAssertEqual(notice.url, "https://www.youtube.com/verify")
        XCTAssertEqual(notice.message, "YouTube requires verifying your phone number before custom playlist covers can be set.")
        XCTAssertTrue(notice.alertMessage.hasPrefix("YouTube Phone Verification Required\n\n"))
    }

    func testOlderManifestDecodesWithNoNewAbilities() throws {
        let json = #"{"id":"example","name":"Example","version":"1","apiVersion":1,"description":"Fixture","roles":["playlistSource"],"executable":{"macos":"fixture"}}"#
        let manifest = try JSONDecoder().decode(PluginManifest.self, from: Data(json.utf8))
        XCTAssertNil(manifest.playlistFeatures)
        XCTAssertFalse(manifest.canCreatePlaylists)
        XCTAssertFalse(manifest.canEditPlaylistDescriptions)
        XCTAssertEqual(manifest.serviceDisplayName, "Example")
        XCTAssertTrue(PluginPlaylistCommand.commands(manifests: [manifest]).isEmpty)
        let encoded = try JSONEncoder().encode(manifest)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertNil(object["playlistFeatures"])
    }

    func testBuiltInPluginsInstalledEarlierKeepTheirAbilities() {
        let manifest = PluginManifest(id: "spotify", name: "Spotify", version: "1", description: "Fixture", roles: ["playlistSource"], executable: [:])
        XCTAssertTrue(manifest.canCreatePlaylists)
        XCTAssertTrue(manifest.canEditPlaylistDescriptions)
    }

    func testFeaturesRequirePlaylistRoleAndUseManifestServiceName() {
        var manifest = PluginManifest(id: "example", name: "Example Plug-in", version: "1", description: "Fixture", serviceName: "Example Service", roles: ["resolver"], executable: [:], playlistFeatures: .init(canCreate: true, canEditDescription: true))
        XCTAssertFalse(manifest.canCreatePlaylists)
        XCTAssertFalse(manifest.canEditPlaylistDescriptions)
        manifest.roles = ["playlistSource"]
        XCTAssertTrue(manifest.canCreatePlaylists)
        XCTAssertTrue(manifest.canEditPlaylistDescriptions)
        XCTAssertEqual(PluginPlaylistCommand.commands(manifests: [manifest]).first?.title, "New Example Service Playlist…")
        manifest.serviceName = nil
        XCTAssertEqual(PluginPlaylistCommand.commands(manifests: [manifest]).first?.title, "New Example Plug-in Playlist…")
    }
}
