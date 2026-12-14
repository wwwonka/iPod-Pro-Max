import Testing
@testable import AppLogic

@Suite struct SpeakerTransitionTests {
    @Test func speakerWavesFollowDirection() {
        #expect(SpeakerTransition(from: 1, to: 3).parts == [.wave(index: 1, visible: true), .wave(index: 2, visible: true)])
        #expect(SpeakerTransition(from: 3, to: 1).parts == [.wave(index: 2, visible: false), .wave(index: 1, visible: false)])
        #expect(SpeakerTransition(from: 2, to: 2).parts.isEmpty)
        #expect(SpeakerTransition(from: -1, to: 2).parts.isEmpty)
    }

    @Test func muteOrdersSlashAndWaves() {
        let mute = SpeakerTransition(from: 2, to: 0)
        #expect(mute.parts == [.wave(index: 1, visible: false), .wave(index: 0, visible: false), .slash(appearing: true)])
        #expect(mute.symbol == "speaker.slash.fill")
        let unmute = SpeakerTransition(from: 0, to: 2)
        #expect(unmute.parts == [.slash(appearing: false), .wave(index: 0, visible: true), .wave(index: 1, visible: true)])
        #expect(unmute.symbol == "speaker.wave.2.fill")
        #expect(SpeakerTransition.level(of: "speaker.slash.fill") == 0)
        #expect(SpeakerTransition.level(of: "speaker.wave.1.fill") == 1)
        #expect(SpeakerTransition.level(of: "speaker.wave.2.fill") == 2)
        #expect(SpeakerTransition.level(of: "speaker.wave.3.fill") == 3)
    }
}
