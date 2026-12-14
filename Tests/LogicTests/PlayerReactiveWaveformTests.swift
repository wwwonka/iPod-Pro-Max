import Testing
@testable import AppLogic
import MediaKit
import iPodKit

@Suite struct PlayerReactiveWaveformTests {
    @Test func silenceAndEnergy() {
        let silence = PlayerReactiveWaveform.amplitudes(levels: [])
        let loud = PlayerReactiveWaveform.amplitudes(levels: Array(repeating: 1, count: 32))
        #expect(silence.count == 64 && silence.allSatisfy { $0 == 0 })
        #expect(loud.first == 0 && loud.last == 0)
        #expect(loud[32] > 0.95 && loud.allSatisfy { $0 >= 0 && $0 <= 1 })
    }
    @Test func stereoAndInvalidLevels() {
        let left = Array(repeating: Float(1), count: 16) + Array(repeating: Float(0), count: 16)
        let right = Array(repeating: Float(0), count: 16) + Array(repeating: Float(1), count: 16)
        #expect(PlayerReactiveWaveform.amplitudes(levels: left) == PlayerReactiveWaveform.amplitudes(levels: right))
        let malformed: [Float] = [.nan, .infinity, -.infinity, -1, 5]
        #expect(PlayerReactiveWaveform.amplitudes(levels: malformed).allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 })
    }
    @Test func coloredRibbonsSharePinnedSilentEnds() {
        let amplitudes = PlayerReactiveWaveform.amplitudes(levels: Array(repeating: 1, count: 32))
        let ribbons = PlayerReactiveWaveform.ribbons(amplitudes: amplitudes)
        #expect(ribbons.count == 3 && ribbons.allSatisfy { $0.count == 64 && $0.first == 0 && $0.last == 0 })
        #expect(ribbons[0] != ribbons[1] && ribbons[1] != ribbons[2])
        #expect(ribbons.flatMap { $0 }.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 })
        #expect(PlayerReactiveWaveform.ribbons(amplitudes: Array(repeating: 0, count: 64)).flatMap { $0 }.allSatisfy { $0 == 0 })
    }
    @Test func livelyWhilePlayingSilentWhenQuiet() {
        let amplitudes = PlayerReactiveWaveform.amplitudes(levels: Array(repeating: 0.5, count: 32))
        let a = PlayerReactiveWaveform.ribbons(amplitudes: amplitudes, phase: 1)
        let b = PlayerReactiveWaveform.ribbons(amplitudes: amplitudes, phase: 1.5)
        #expect(a != b, "The same audio still moves over time")
        #expect((a + b).allSatisfy { $0.first == 0 && $0.last == 0 && $0.allSatisfy { $0 >= 0 && $0 <= 1 } })
        let silent = PlayerReactiveWaveform.ribbons(amplitudes: Array(repeating: 0, count: 64), phase: 3)
        #expect(silent.flatMap { $0 }.allSatisfy { $0 == 0 })
        // The wave reaches across the LCD: well raised a tenth of the way in from each end.
        #expect(amplitudes[6] > 0.3 && amplitudes[57] > 0.3)
    }
}
