import XCTest
@testable import PlaybackKit
import MediaKit
import iPodKit

final class PlayerSpectrumTests: XCTestCase {
    func testPeaksFadeInTheOrderTheirColumnsExtinguish() {
        var peaks = PlayerSpectrumPeakRelease()
        peaks.show(); peaks.pause(at: 10, levels: [0, 0.2, 1], animated: true)
        peaks.advance(to: 10.05)
        XCTAssertEqual(peaks.opacities[0], 0)
        XCTAssertEqual(peaks.opacities[1], 1)
        XCTAssertEqual(peaks.opacities[2], 1)
        peaks.advance(to: 10.7)
        XCTAssertTrue(peaks.opacities.allSatisfy { $0 == 0 || $0 == 1 })
        peaks.advance(to: 12.2)
        XCTAssertTrue(peaks.opacities.allSatisfy { $0 == 0 })
        XCTAssertFalse(peaks.isReleasing)
        peaks.show(); peaks.pause(at: 20, levels: [1], animated: true); peaks.show(); peaks.advance(to: 22)
        XCTAssertEqual(peaks.opacity, 1); XCTAssertFalse(peaks.isReleasing)
        peaks.pause(at: 22, levels: [1], animated: false)
        XCTAssertEqual(peaks.opacity, 0)
    }
    func testSpectrumPauseReleasesToDarkAndStops() {
        var release = PlayerSpectrumRelease()
        release.show([1, 0.6])
        release.pause(at: 10, animated: true)
        XCTAssertTrue(release.isReleasing)
        release.advance(to: 11.0)
        XCTAssertLessThan(release.levels[0], 1)
        XCTAssertLessThan(release.levels[1], 0.6)
        release.advance(to: 12.0)
        XCTAssertFalse(release.isReleasing)
        XCTAssertTrue(release.levels.allSatisfy { $0 == 0 })
        release.advance(to: 20)
        XCTAssertTrue(release.levels.allSatisfy { $0 == 0 })
    }
    func testSpectrumPlayRisesGraduallyPerBand() {
        var release = PlayerSpectrumRelease()
        let targets = [Float](repeating: 0.8, count: 32)
        release.beginRise(at: 10, animated: true)
        XCTAssertTrue(release.isRising)
        release.show(targets, at: 10.0)
        XCTAssertTrue(release.levels.allSatisfy { $0 == 0 })
        release.show(targets, at: 10.16)
        XCTAssertTrue(release.levels.contains { $0 > 0 && $0 < 0.8 })
        release.show(targets, at: 11.0)
        XCTAssertFalse(release.isRising)
        XCTAssertTrue(release.levels.allSatisfy { abs($0 - 0.8) < 0.001 })
    }
    func testSpectrumResumeInterruptsReleaseAndReducedMotionSettlesImmediately() {
        var release = PlayerSpectrumRelease()
        release.show([1]); release.pause(at: 0, animated: true)
        release.advance(to: 0.1)
        release.show([0.8]); release.advance(to: 1)
        XCTAssertFalse(release.isReleasing)
        XCTAssertEqual(release.levels[0], 0.8)
        release.pause(at: 2, animated: false)
        XCTAssertFalse(release.isReleasing)
        XCTAssertTrue(release.levels.allSatisfy { $0 == 0 })
        release.pause(at: 3, animated: true)
        XCTAssertFalse(release.isReleasing)
    }
    func testSpectrumInterpolationMonoDuplicationAndPeakDecay() {
        let timeline = PlayerSpectrum(frames: [Array(repeating: 0, count: 16), Array(repeating: 255, count: 16)], framesPerSecond: 20)
        XCTAssertEqual(timeline.levels(at: 0.025), Array(repeating: Float(0.5), count: 32))
        XCTAssertEqual(timeline.levels(at: 5), Array(repeating: Float(1), count: 32))
        var peaks = PlayerSpectrumPeaks()
        peaks.update(levels: Array(repeating: 1, count: 32), elapsed: 0)
        peaks.update(levels: Array(repeating: 0, count: 32), elapsed: 1)
        XCTAssertEqual(peaks.values[0], 0.6, accuracy: 0.001)
        peaks.update(levels: Array(repeating: 0.2, count: 32), elapsed: 0, reset: true)
        XCTAssertEqual(peaks.values[0], 0.2)
    }
}
