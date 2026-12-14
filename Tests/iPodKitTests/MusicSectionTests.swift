import Foundation
import Testing
@testable import iPodKit
import LibraryKit

@Suite struct MusicSectionDatabaseTests {
    @Test func privateMHODRoundTripsAcrossITunesDB() throws {
        var db = ITunesDatabase.empty(named: "Test")
        var t1 = IPodTrack(dbid: 1); t1.title = "Track 1"; t1.section = .pop
        var t2 = IPodTrack(dbid: 2); t2.title = "Track 2"; t2.section = .soundtrack
        var t3 = IPodTrack(dbid: 3); t3.title = "Track 3"; t3.section = .classical
        db.tracks = [t1, t2, t3]
        db.playlists[0].memberDBIDs = db.tracks.map(\.dbid)

        let bytes = try ITunesDBWriter(database: db).write().data
        let parsed = try ITunesDBReader(data: bytes).parse()
        #expect(parsed.tracks.count == 3)
        #expect(parsed.tracks[0].section == .pop)
        #expect(parsed.tracks[1].section == .soundtrack)
        #expect(parsed.tracks[2].section == .classical)
    }
}

@Suite struct TransferProgressTextTests {
    @Test func totalGrowsWithQueuedItems() {
        let p = SyncProgress(phase: "Copying", detail: "2 of 5: Song", item: 2, itemCount: 5, itemName: "Song")
        #expect(TransferProgressText.detail(p, done: 0, queued: 0) == "Copying 2 of 5: Song")
        #expect(TransferProgressText.detail(p, done: 3, queued: 4) == "Copying 5 of 12: Song")
        #expect(TransferProgressText.detail(SyncProgress(phase: "Artwork", detail: "1 of 2 covers"), done: 0, queued: 3) == "Artwork: 1 of 2 covers")
    }
}
