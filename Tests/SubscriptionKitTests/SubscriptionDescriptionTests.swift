import Foundation
import XCTest
import PluginKit
import SubscriptionKit

final class SubscriptionDescriptionTests: XCTestCase {
    func testDescriptionAbilityUsesManifestWithoutAddingSavedFields() throws {
        let entry = SubscriptionEntry(sourcePluginID: "example", sourceName: "Example", sourceURL: "https://example.invalid/playlist", sourcePlaylistID: "fixture", title: "Fixture")
        var manifest = PluginManifest(id: "example", name: "Example", version: "1", description: "Fixture", roles: ["playlistSource"], executable: [:], playlistFeatures: .init(canEditDescription: true))
        XCTAssertTrue(entry.hasDescription(manifest: manifest))
        manifest.id = "different"
        XCTAssertFalse(entry.hasDescription(manifest: manifest))
        XCTAssertFalse(entry.hasDescription(manifest: nil))
        let encoded = try JSONEncoder().encode(entry)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertNil(object["hasDescription"])
        XCTAssertNil(object["playlistFeatures"])
        XCTAssertEqual(try JSONDecoder().decode(SubscriptionEntry.self, from: encoded), entry)
    }
}
