import Foundation
import Testing
@testable import AppLogic

@Suite struct AlbumGridZoomTests {
    private let limits = 96.0...280.0

    @Test func smallDeltasSurviveAndRoundTrip() throws {
        var zoom = AlbumGridZoom()
        zoom.begin(size: 160, anchor: nil)
        var size = 160.0
        for _ in 0..<100 {
            let sizeStep = zoom.advance(delta: 0.0001, speed: 1.35, limits: limits)
            size = try #require(sizeStep)
        }
        #expect(abs(size - 160 * exp(0.0135)) < 1e-9)
        let reversedStep = zoom.advance(delta: -0.01, speed: 1.35, limits: limits)
        let reversed = try #require(reversedStep)
        #expect(abs(reversed - 160) < 1e-9)
    }

    @Test func reversalRespondsImmediatelyAtBothLimits() throws {
        var zoom = AlbumGridZoom()
        zoom.begin(size: 160, anchor: nil)
        #expect(zoom.advance(delta: 10, speed: 1, limits: limits) == 280)
        let smallerStep = zoom.advance(delta: -0.01, speed: 1, limits: limits)
        let smaller = try #require(smallerStep)
        #expect(smaller < 280)
        #expect(zoom.advance(delta: -10, speed: 1, limits: limits) == 96)
        let largerStep = zoom.advance(delta: 0.01, speed: 1, limits: limits)
        let larger = try #require(largerStep)
        #expect(larger > 96)
    }

    @Test func rewrappingKeepsTheSameCoverPointAndRespectsInsets() {
        let anchor = AlbumGridZoom.Anchor(item: 37, pointerY: 1050, originY: 800, coverY: 1010, height: 160)
        #expect(anchor.item == 37)
        #expect(anchor.origin(coverY: 1700, height: 240, limits: -64...2000) == 1510)
        #expect(anchor.origin(coverY: 1700, height: 240, limits: -64...1200) == 1200)
        #expect(anchor.origin(coverY: 24, height: 96, limits: -64...2000) == -64)
        #expect(anchor.origin(coverY: 1010, height: 160, limits: -64...2000) == 800)
    }

    @Test func gutterUsesNearestEdgeEvenInShortContent() {
        let anchor = AlbumGridZoom.Anchor(item: 0, pointerY: 200, originY: -50, coverY: 24, height: 160)
        #expect(anchor.origin(coverY: 24, height: 200, limits: -50...500) == -10)
        #expect(anchor.origin(coverY: 24, height: 200, limits: -50 ... -50) == -50)
    }

    @Test func cancellationKeepsDisplayedSizeOnceAndNextGestureStartsFresh() throws {
        var zoom = AlbumGridZoom()
        zoom.begin(size: 160, anchor: .init(item: 2, pointerY: 80, originY: 0, coverY: 24, height: 160))
        _ = zoom.advance(delta: 0.2, speed: 1, limits: limits)
        #expect(zoom.finish(displayedSize: 195) == 195)
        #expect(!zoom.active && zoom.anchor == nil)
        #expect(zoom.finish(displayedSize: 195) == nil)
        #expect(zoom.advance(delta: 0.1, speed: 1, limits: limits) == nil)
        zoom.begin(size: 195, anchor: nil)
        let nextStep = zoom.advance(delta: -0.1, speed: 1, limits: limits)
        let next = try #require(nextStep)
        #expect(abs(next - 195 * exp(-0.1)) < 1e-9)
        #expect(zoom.finish(displayedSize: next) == next)
    }

    @Test func reloadCanMoveOrRemoveTheAnchorWithoutResettingScale() {
        var zoom = AlbumGridZoom()
        zoom.begin(size: 160, anchor: .init(item: 6, pointerY: 80, originY: 0, coverY: 24, height: 160))
        zoom.relocateAnchor(to: 3)
        #expect(zoom.anchor?.item == 3)
        zoom.relocateAnchor(to: nil)
        #expect(zoom.active && zoom.anchor == nil)
        #expect(zoom.advance(delta: 0, speed: 1, limits: limits) == 160)
    }

    @Test func stationaryGestureDoesNotCommit() {
        var zoom = AlbumGridZoom()
        zoom.begin(size: 280, anchor: nil)
        #expect(zoom.advance(delta: .nan, speed: 1, limits: limits) == nil)
        #expect(zoom.advance(delta: 0.1, speed: 1, limits: limits) == 280)
        #expect(zoom.finish(displayedSize: 280) == nil)
        #expect(!zoom.active)
    }
}
