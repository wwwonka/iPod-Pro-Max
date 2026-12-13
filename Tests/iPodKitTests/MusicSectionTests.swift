import Foundation
import Testing
@testable import iPodKit

@Suite struct MusicSectionTests {
    @Test func detectsSectionsFromTagsAndLegacyFallback() {
        #expect(MusicSection.of(genre: " classical", compilation: false) == .classical)
        #expect(MusicSection.of(genre: "Soundtrack", compilation: true) == .soundtrack)
        #expect(MusicSection.of(genre: "Soundtrack", compilation: false) == .pop)
        #expect(MusicSection.of(genre: "Rock", compilation: true) == .pop)

        // Explicit IPPM_SECTION overrides genre inference cleanly (real Classical/Soundtrack genres allowed).
        #expect(MusicSection.resolve(explicit: .classical, genre: "Baroque", compilation: false) == .classical)
        #expect(MusicSection.resolve(explicit: .soundtrack, genre: "Film Score", compilation: false) == .soundtrack)
        #expect(MusicSection.resolve(explicit: .pop, genre: "Classical", compilation: true) == .pop)
    }

    @Test func noneDecodesAndParsesAsPop() throws {
        #expect(MusicSection(tagValue: "none") == .pop)
        #expect(MusicSection(tagValue: "POP") == .pop)
        #expect(MusicSection(tagValue: "Classical") == .classical)
        #expect(MusicSection(tagValue: "soundtrack") == .soundtrack)
        #expect(MusicSection(tagValue: "unknown") == nil)

        let decoded = try JSONDecoder().decode(MusicSection.self, from: Data(#""none""#.utf8))
        #expect(decoded == .pop)
    }

    @Test func appliesExactFirmwareTagsAndPopFallback() {
        #expect(MusicSection.soundtrack.apply(genre: "Rock", compilation: false) == ("Soundtrack", true))
        #expect(MusicSection.classical.apply(genre: "Soundtrack", compilation: true) == ("Classical", false))
        #expect(MusicSection.pop.apply(genre: "Soundtrack", compilation: true) == (nil, false))
        #expect(MusicSection.pop.apply(genre: "Classical", compilation: true) == (nil, true))
        #expect(MusicSection.pop.apply(genre: "Rock", compilation: true) == ("Rock", true))
    }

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
