import XCTest
@testable import PlaybackKit
import MediaKit
import iPodKit

final class PlayerCompletionTests: XCTestCase {
    func testInsertMoveRemoveAndClearKeepPlayingTrack() {
        var queue = PlaybackQueue(); queue.start(ids: ["a", "b", "c", "d"], at: "a")
        queue.insert(["c", "c", "x", "a"], at: 0)
        XCTAssertEqual(queue.ids, ["a", "c", "x", "b", "d"])
        queue.move("d", to: 0); XCTAssertEqual(queue.upcoming.first, "d")
        queue.remove(["a", "c"]); XCTAssertEqual(queue.current, "a"); XCTAssertFalse(queue.ids.contains("c"))
        queue.clearUpcoming(); XCTAssertEqual(queue.ids, ["a"])
    }
    func testShuffleManualOrderRestoresOriginalWithNewInsertions() {
        var queue = PlaybackQueue(); queue.start(ids: ["a", "b", "c", "d"], at: "b")
        queue.setShuffled(true); queue.move("d", to: 0)
        XCTAssertEqual(queue.upcoming.first, "d")
        queue.insert(["new"], at: 0)
        queue.setShuffled(false)
        XCTAssertEqual(queue.ids, ["a", "b", "new", "c", "d"])
        XCTAssertEqual(queue.current, "b")
        XCTAssertTrue(queue.jump(to: "new")); XCTAssertFalse(queue.jump(to: "missing"))
    }
    func testLibraryRemovalAndPopoverRemovalHaveSeparateCurrentTrackRules() {
        var queue = PlaybackQueue()
        queue.start(ids: ["a", "b", "c", "d"], at: "b")
        queue.remove(["b", "c"])
        XCTAssertEqual(queue.current, "b")
        XCTAssertEqual(queue.ids, ["a", "b", "d"])
        queue.remove(ids: ["b"])
        XCTAssertEqual(queue.current, "d")
        XCTAssertEqual(Array(queue.currentAndUpcoming), ["d"])
        queue.remove(ids: ["a", "d"])
        XCTAssertNil(queue.current)
    }

    func testGroupMovePreservesOrderAndProtectsCurrentTrack() {
        var queue = PlaybackQueue()
        queue.start(ids: ["a", "b", "c", "d", "e", "f"], at: "a")
        queue.move(["b", "c"], to: 5)
        XCTAssertEqual(queue.ids, ["a", "d", "e", "f", "b", "c"])
        queue.move(["e", "c"], to: 0)
        XCTAssertEqual(queue.ids, ["a", "e", "c", "d", "f", "b"])
        queue.move(["a", "missing", "e", "e"], to: 5)
        XCTAssertEqual(queue.current, "a")
        XCTAssertEqual(Set(queue.ids), Set(["a", "b", "c", "d", "e", "f"]))
        XCTAssertEqual(queue.ids.count, 6)
    }





    func testSpectrumStereoFrequenciesAndVersionedRoundTrip() {
        let analyzer = SpectrumAnalyzer(sampleRate: 44100)
        for sample in 0..<44100 {
            let t = Double(sample) / 44100
            analyzer.consume(left: Float(sin(t * 2 * .pi * 440) * 0.8), right: Float(sin(t * 2 * .pi * 3000) * 0.8))
        }
        let spectrum = analyzer.result()
        XCTAssertEqual(spectrum.frames.count, 20)
        let frame = spectrum.frames[10]
        XCTAssertEqual(frame.count, 32)
        let left = Array(frame.prefix(16)), right = Array(frame.suffix(16))
        XCTAssertGreaterThan(right.firstIndex(of: right.max()!)!, left.firstIndex(of: left.max()!)!)
        let data = SpectrumFile.encode(spectrum)
        XCTAssertEqual(SpectrumFile.decode(data)?.frames, spectrum.frames)
        XCTAssertNil(SpectrumFile.decode(Data("IPSP0002".utf8)))
        XCTAssertNil(SpectrumFile.decode(data + Data([1])))
        XCTAssertEqual(SpectrumFile.decode(SpectrumFile.header)?.frames.count, 0)
    }
    func testPortableFFTWorkspaceTransformsImpulseWithoutStaleValues() {
        var real = [Float](repeating: 0, count: 2048), imaginary = real
        real[0] = 1
        real.withUnsafeMutableBufferPointer { real in
            imaginary.withUnsafeMutableBufferPointer { imaginary in SpectrumAnalyzer.fft(real, imaginary) }
        }
        XCTAssertTrue(real.allSatisfy { abs($0 - 1) < 0.0001 })
        XCTAssertTrue(imaginary.allSatisfy { abs($0) < 0.0001 })
    }

    @MainActor func testSimulatedSessionReceivesCommandsAndStates() {
        let session = SimulatedMediaSession()
        var commands: [MediaSessionCommand] = []; session.onCommand = { commands.append($0) }
        session.publish(.init(title: "Track", rate: 1.5, status: .playing, spoken: true))
        session.send(.pause); session.send(.seek(12)); session.send(.skip(30))
        XCTAssertEqual(commands, [.pause, .seek(12), .skip(30)])
        XCTAssertEqual(session.publications.count, 1); XCTAssertEqual(session.publications.first?.rate, 1.5)
    }
}
