import XCTest
@testable import iPodKit
import LibraryKit

final class SyncPlannerTests: XCTestCase {
    func testPlanCategorizesAdditionsRemovalsKeepsAndLyricsFix() throws {
        let kept = LibraryTrack(path: "/fixture/kept.mp3", title: "Kept", fileSize: 100, fileExtension: "mp3")
        let fix = LibraryTrack(path: "/fixture/lyrics.mp3", title: "Fix Lyrics", fileSize: 200, fileExtension: "mp3")
        let add = LibraryTrack(path: "/fixture/added.mp3", title: "Added", fileSize: 300, fileExtension: "mp3")
        let missing = LibraryTrack(path: "/fixture/missing.mp3", title: "Gone", fileSize: 50, fileExtension: "mp3")
        let inputs: [SyncPlanner.TrackInput] = [
            .init(track: kept, sourceExists: true, onDevice: 10, needsLyricsFix: false),
            .init(track: fix, sourceExists: true, onDevice: 11, needsLyricsFix: true),
            .init(track: add, sourceExists: true, onDevice: nil, needsLyricsFix: false),
            .init(track: missing, sourceExists: false, onDevice: nil, needsLyricsFix: false),
        ]
        var deviceTracks = (10...13).map { IPodTrack(dbid: UInt64($0)) }
        deviceTracks[1].fileSize = 200
        deviceTracks[2].fileSize = 400
        var record = DeviceSyncRecord(deviceID: "test-dev", deviceName: "Test iPod")
        record.trackDBIDs = [kept.id: 10, fix.id: 11, UUID(): 12]

        var options = SyncOptions()
        options.removeUnknownTracks = false
        options.preservedOtherHostDBIDs = [13]
        let plan = SyncPlanner.build(tracks: inputs, episodes: [], deviceTracks: deviceTracks,
                                     record: record, options: options, photoBytes: nil)

        XCTAssertEqual(plan.additions.map(\.source), [fix.url, add.url])
        XCTAssertEqual(plan.removals.map(\.dbid), [11, 12])
        XCTAssertEqual(plan.trackIDByDBID, [10: kept.id])
        XCTAssertEqual(plan.keptCount, 1)
        XCTAssertEqual(plan.failedMessages, ["Missing file: Gone"])
        XCTAssertEqual(plan.bytesNeeded, 500)
        XCTAssertTrue(plan.notes.contains { $0.contains("Fix Lyrics") })
        XCTAssertNoThrow(try plan.checkSpace(.init(total: 1_000_000_000, free: 100_000_000)))
        XCTAssertThrowsError(try plan.checkSpace(.init(total: 1_000_000_000, free: 100)))
    }
}
