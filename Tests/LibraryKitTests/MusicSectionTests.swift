import Foundation
import LibraryKit
import Testing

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
}
