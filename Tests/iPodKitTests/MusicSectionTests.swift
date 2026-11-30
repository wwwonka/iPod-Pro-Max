import Testing
@testable import iPodKit

@Suite struct MusicSectionTests {
    @Test func detectsSections() {
        #expect(MusicSection.of(genre: " classical", compilation: false) == .classical)
        #expect(MusicSection.of(genre: "Soundtrack", compilation: true) == .soundtrack)
        #expect(MusicSection.of(genre: "Soundtrack", compilation: false) == .none)
        #expect(MusicSection.of(genre: "Rock", compilation: true) == .none)
    }

    @Test func appliesExactFirmwareTags() {
        #expect(MusicSection.soundtrack.apply(genre: "Rock", compilation: false) == ("Soundtrack", true))
        #expect(MusicSection.classical.apply(genre: "Soundtrack", compilation: true) == ("Classical", false))
    }

    @Test func noneClearsOnlySectionTags() {
        #expect(MusicSection.none.apply(genre: "Soundtrack", compilation: true) == (nil, false))
        #expect(MusicSection.none.apply(genre: "Classical", compilation: true) == (nil, true))
        #expect(MusicSection.none.apply(genre: "Rock", compilation: true) == ("Rock", true))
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
