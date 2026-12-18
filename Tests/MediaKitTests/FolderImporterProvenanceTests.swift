import XCTest
@testable import MediaKit
import LibraryKit

final class FolderImporterProvenanceTests: XCTestCase {
    /// A file a plug-in downloaded stays known as such when its tags are changed by another app:
    /// that is what keeps an unofficial song out of the library.
    func testRescanningAChangedFileKeepsThePlugInThatBroughtIt() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let music = dir.appendingPathComponent("Music"), artwork = dir.appendingPathComponent("Artwork")
        try FileManager.default.createDirectory(at: music, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = music.appendingPathComponent("song.aiff")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/System/Library/Sounds/Ping.aiff"), to: url)

        let first = await FolderImporter.scan(folder: music, artworkDir: artwork)
        var known = try XCTUnwrap(first.tracks.first)
        known.sourcePluginID = "youtube-music"
        known.sourceTrackID = "vid"
        var retagged = known
        retagged.title = "Retagged elsewhere"
        try await TagWriter.writeTags(for: retagged)

        let second = await FolderImporter.scan(folder: music, artworkDir: artwork, cached: [known])
        let track = try XCTUnwrap(second.tracks.first)
        XCTAssertEqual(track.title, "Retagged elsewhere")
        XCTAssertEqual(track.id, known.id)
        XCTAssertEqual(track.sourcePluginID, "youtube-music")
        XCTAssertEqual(track.sourceTrackID, "vid")
    }
}
