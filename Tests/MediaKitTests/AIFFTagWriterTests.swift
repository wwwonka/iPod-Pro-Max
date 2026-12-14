import XCTest
@testable import MediaKit
import LibraryKit

/// AIFF tags are written in pure Swift (an "ID3 " chunk), never through ffmpeg.
final class AIFFTagWriterTests: XCTestCase {
    func testWritesID3ChunkAndKeepsAudio() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("song.aiff")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/System/Library/Sounds/Ping.aiff"), to: url)
        let before = try Data(contentsOf: url)
        guard let ssnd = before.range(of: Data("SSND".utf8)) else { return XCTFail("no audio chunk") }

        for title in ["First", "Second"] { // the second write replaces the first chunk
            var track = LibraryTrack(path: url.path, title: title, fileExtension: "aiff")
            track.artist = "Blank & Jones"
            try await TagWriter.writeTags(for: track)
        }
        let after = try Data(contentsOf: url)
        XCTAssertEqual(after.prefix(4), Data("FORM".utf8))
        // FORM's size covers exactly the rest of the file.
        let formSize = after.subdata(in: 4..<8).reduce(0) { $0 << 8 | Int($1) }
        XCTAssertEqual(formSize, after.count - 8)
        // One ID3 chunk, the new title, and the audio untouched.
        XCTAssertEqual(after.ranges(of: Data("ID3 ".utf8)).count, 1)
        XCTAssertNotNil(after.range(of: Data("Second".utf8)))
        XCTAssertNil(after.range(of: Data("First".utf8)))
        let audio = before.subdata(in: ssnd.lowerBound..<before.count)
        XCTAssertNotNil(after.range(of: audio.prefix(4096)))
    }
}
