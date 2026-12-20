import Testing
@testable import AppLogic

@Suite struct SidebarSwipeSessionTests {
    @Test func locksAxisAndKeepsSignedDeltasUntilTakeover() {
        var s = SidebarSwipeSession()
        #expect((s.move(dx: -2, dy: 1, time: 0, position: 80)) == false)
        #expect((s.move(dx: 4, dy: 0, time: 0, position: 90)) == true)
        #expect(s.position(width: 200, count: 3, page: 0) == 92)
        #expect((s.move(dx: 20, dy: 80, time: 0, position: 150)) == true)
        #expect(s.position(width: 200, count: 3, page: 0) == 112)
        s.begin()
        #expect((s.move(dx: 2, dy: 5, time: 0, position: 0)) == false)
        #expect((s.move(dx: 50, dy: 0, time: 0, position: 0)) == false)
        #expect(s.axis == .vertical)
    }

    @Test func continuousTravelAndReversalWithinOnePage() {
        var s = SidebarSwipeSession()
        s.move(dx: 240, dy: 0, time: 0, position: 0)
        let past = s.position(width: 200, count: 4, page: 0)
        #expect(past > 200 && past < 216)
        s.move(dx: -240, dy: 0, time: 0, position: 0)
        #expect((s.position(width: 200, count: 4, page: 0)) == 0)
        s.move(dx: 251, dy: 0, time: 0, position: 0)
        #expect((s.finish(from: 0, width: 200, count: 4, time: 0, cancelled: false)) == 1)
    }

    @Test func dragStopsOnePageAwayEitherWay() {
        for (page, dx) in [(1, 10_000.0), (1, -10_000), (2, 10_000), (2, -10_000)] {
            var s = SidebarSwipeSession()
            s.move(dx: dx, dy: 0, time: 0, position: Double(page * 200))
            let x = s.position(width: 200, count: 5, page: page)
            let low = Double(page - 1) * 200, high = Double(page + 1) * 200
            #expect(x >= low - SidebarSwipeSession.rubberBandMax && x <= high + SidebarSwipeSession.rubberBandMax)
            #expect(dx > 0 ? x > high : x < low)
            let pages = SidebarSwipeSession.pageRange(at: x, width: 200, count: 5,
                                                      within: s.bounds(width: 200, count: 5, page: page))
            #expect(pages == (dx > 0 ? (page + 1)...(page + 1) : (page - 1)...(page - 1)))
        }
    }

    @Test func catchingASpringOutsideTheBoundsDoesNotJump() {
        for (page, origin, count) in [(3, 240.0, 5), (1, 760.0, 5)] {
            var s = SidebarSwipeSession()
            s.move(dx: 10, dy: 0, time: 0, position: origin)
            s.move(dx: -10, dy: 0, time: 0, position: origin)
            #expect((s.position(width: 200, count: count, page: page)) == origin)
            let pages = SidebarSwipeSession.pageRange(at: origin, width: 200, count: count,
                                                      within: s.bounds(width: 200, count: count, page: page))
            #expect(pages == Int(origin / 200)...Int((origin / 200).rounded(.up)))
        }
    }

    @Test func reversingAfterALongDragAnswersAtOnce() {
        var s = SidebarSwipeSession()
        s.move(dx: 600, dy: 0, time: 0, position: 200)
        let stopped = s.position(width: 200, count: 5, page: 1)
        s.move(dx: -100, dy: 0, time: 0, position: 200)
        let back = s.position(width: 200, count: 5, page: 1)
        #expect(stopped - back > 8)
    }

    @Test func edgesResistAndNeverLeaveTheRail() {
        for (page, dx) in [(0, -100.0), (2, 100.0)] {
            var s = SidebarSwipeSession()
            let start = Double(page * 200)
            s.move(dx: dx, dy: 0, time: 0, position: start)
            let band = abs(s.position(width: 200, count: 3, page: page) - start)
            #expect(band > 0 && band < SidebarSwipeSession.rubberBandMax)
            #expect(s.finish(from: page, width: 200, count: 3, time: 0, cancelled: false) == page)
        }
    }

    @Test func repeatedFlicksCatchEarlySpringAndReverse() {
        var s = SidebarSwipeSession()
        s.move(dx: 45, dy: 0, time: 0, position: 70)
        #expect(s.position(width: 200, count: 4, page: 1) == 115)
        #expect(s.finish(from: 1, width: 200, count: 4, time: 0, cancelled: false) == 2)
        #expect(s.consumesMomentum)
        s.begin()
        #expect(!s.consumesMomentum)
        s.move(dx: -45, dy: 0, time: 0, position: 320)
        #expect(s.position(width: 200, count: 4, page: 2) == 275)
        #expect(s.finish(from: 2, width: 200, count: 4, time: 0, cancelled: false) == 1)
    }

    @Test func cancellationReturnsToInterruptedDestination() {
        var s = SidebarSwipeSession()
        s.move(dx: -80, dy: 0, time: 0, position: 175)
        #expect(s.finish(from: 1, width: 200, count: 3, time: 0, cancelled: true) == 1)
        #expect(s.axis == .undecided)
        s.begin()
        s.move(dx: 3, dy: 0, time: 0, position: 100)
        s.move(dx: 3, dy: 0, time: 0, position: 120)
        #expect(s.finish(from: 1, width: 200, count: 3, time: 0, cancelled: false) == 1)
    }

    @Test func keepsEveryPageCrossedDuringInterruptedSnap() {
        #expect(SidebarSwipeSession.pageRange(at: 80, width: 200, count: 4) == 0...1)
        #expect(SidebarSwipeSession.pageRange(at: 80, width: 200, count: 4, through: 2) == 0...2)
        #expect(SidebarSwipeSession.pageRange(at: 480, width: 200, count: 4, through: 1) == 1...3)
        #expect(SidebarSwipeSession.pageRange(at: 200, width: 200, count: 4) == 1...1)
        #expect(SidebarSwipeSession.pageRange(at: -8, width: 200, count: 4) == 0...0)
        #expect(SidebarSwipeSession.pageRange(at: 608, width: 200, count: 4) == 3...3)
    }

    @Test func reversingAtAnEdgeRetracesTheRubberBand() {
        var s = SidebarSwipeSession()
        s.move(dx: -80, dy: 0, time: 0, position: 0)
        let edge = s.position(width: 200, count: 2, page: 0)
        s.begin()
        s.move(dx: 90, dy: 0, time: 0, position: edge)
        #expect(abs(s.position(width: 200, count: 2, page: 0) - 10) < 0.001)
    }

    @Test func fastReturnToOriginHasNoDirection() {
        for dx in [-10.0, 10.0] {
            var s = SidebarSwipeSession()
            s.move(dx: dx, dy: 0, time: 0, position: 200)
            s.move(dx: -dx, dy: 0, time: 0.01, position: 200)
            #expect(s.position(width: 200, count: 3, page: 1) == 200)
            #expect(s.finish(from: 1, width: 200, count: 3, time: 0.01, cancelled: false) == 1)
        }
    }

    @Test func wideOrFastSwipeNeverSkipsMoreThanOnePagePerGesture() {
        for (start, dx, expected) in [
            (0, 600.0, 1),
            (1, 600.0, 2),
            (3, -600.0, 2),
            (0, -600.0, 0),
            (4, 600.0, 4),
        ] {
            var s = SidebarSwipeSession()
            s.move(dx: 20, dy: 0, time: 0, position: Double(start * 200))
            s.move(dx: dx - 20, dy: 0, time: 0.005, position: Double(start * 200))
            #expect(s.finish(from: start, width: 200, count: 5, time: 0.008, cancelled: false) == expected)
        }
    }

    @Test func consecutiveGesturesAdvanceOnePageAtATime() {
        var s = SidebarSwipeSession()
        s.move(dx: 400, dy: 0, time: 0, position: 0)
        let first = s.finish(from: 0, width: 200, count: 4, time: 0.01, cancelled: false)
        #expect(first == 1)

        // Second distinct gesture catches the spring mid-flight from page 1 toward page 2.
        s.begin()
        s.move(dx: 250, dy: 0, time: 0.05, position: 90)
        let second = s.finish(from: first, width: 200, count: 4, time: 0.06, cancelled: false)
        #expect(second == 2)

        // Third gesture reverses one page back.
        s.begin()
        s.move(dx: -300, dy: 0, time: 0.1, position: 310)
        let third = s.finish(from: second, width: 200, count: 4, time: 0.11, cancelled: false)
        #expect(third == 1)
    }

    /// A gesture from page 1 of 4, 200 points wide: `travel` at a steady `speed`, an event every 1/120 s.
    private func swipe(_ travel: Double, speed: Double, dy: Double = 0, pause: Double = 0.008, cancelled: Bool = false) -> Int {
        var s = SidebarSwipeSession()
        s.move(dx: 0, dy: 0, time: 0, position: 200)
        let steps = max(1, Int((abs(travel) / speed * 120).rounded(.up)))
        for step in 1...steps {
            s.move(dx: travel / Double(steps), dy: dy / Double(steps), time: Double(step) / 120, position: 200)
        }
        return s.finish(from: 1, width: 200, count: 4, time: Double(steps) / 120 + pause, cancelled: cancelled)
    }

    @Test(arguments: [(1.0, 2), (-1, 0)]) func aSlowDragTurnsThePageOnlyPastItsShare(_ sign: Double, _ next: Int) {
        for travel in [8.0, 30, 60, 100, 118] { #expect(swipe(sign * travel, speed: 150) == 1, "\(travel) goes back") }
        for travel in [122.0, 180] { #expect(swipe(sign * travel, speed: 150) == next, "\(travel) turns") }
    }

    @Test(arguments: [(1.0, 2), (-1, 0)]) func aFlickIsShortButFrankAndTurnsOnePage(_ sign: Double, _ next: Int) {
        #expect(swipe(sign * 45, speed: 900) == next)
        #expect(swipe(sign * 38, speed: 900) == 1, "too short")
        #expect(swipe(sign * 80, speed: 600) == 1, "too slow")
        #expect(swipe(sign * 45, speed: 900, pause: 0.2) == 1, "the fingers had stopped")
        #expect(swipe(sign * 2_000, speed: 20_000) == next, "one page, however strong")
    }

    @Test func eventsCloseTogetherMakeNoFlick() {
        var s = SidebarSwipeSession()
        for step in 0...30 { s.move(dx: 2, dy: 0, time: Double(step) / 60, position: 200) }
        // 5 points in a millisecond: 5000 points per second, for that event alone.
        s.move(dx: 5, dy: 0, time: 0.501, position: 200)
        #expect(s.finish(from: 1, width: 200, count: 4, time: 0.505, cancelled: false) == 1)
    }

    @Test func aDiagonalStaysTheListsOrGoesBack() {
        var s = SidebarSwipeSession()
        #expect(!s.move(dx: 6, dy: 5, time: 0, position: 200) && s.axis == .vertical, "the list scrolls")
        // Sideways at first, then bent away.
        s.begin()
        s.move(dx: 10, dy: 0, time: 0, position: 200)
        for step in 1...30 { s.move(dx: 4, dy: 4, time: Double(step) / 120, position: 200) }
        #expect(s.axis == .horizontal && s.finish(from: 1, width: 200, count: 4, time: 0.26, cancelled: false) == 1)
        #expect(swipe(140, speed: 300, dy: 40) == 2, "a natural arc still turns")
    }

    @Test func thrownBackItGoesBackAndCancelledAlways() {
        var s = SidebarSwipeSession()
        for step in 0...10 { s.move(dx: 18, dy: 0, time: Double(step) / 60, position: 200) }
        for step in 1...5 { s.move(dx: -12, dy: 0, time: 0.1667 + Double(step) / 60, position: 200) }
        #expect(s.finish(from: 1, width: 200, count: 4, time: 0.255, cancelled: false) == 1)
        #expect(swipe(190, speed: 300, cancelled: true) == 1 && swipe(60, speed: 2_000, cancelled: true) == 1)
    }

    @Test func nextPageSitsOnTheRight() {
        #expect(SidebarSwipeSession.pageOffset(1, at: 0, width: 200) == 200)
        #expect(SidebarSwipeSession.pageOffset(1, at: 200, width: 200) == 0)
        #expect(SidebarSwipeSession.pageOffset(0, at: 50, width: 200) == -50)
    }

    @Test(arguments: [(0.0, 1.0, 0.0), (0.25, 0.75, 0.25), (0.5, 0.5, 0.5), (0.75, 0.25, 0.75), (1, 0, 1)])
    func theHighlightIsSharedAsThePagesAre(_ progress: Double, _ source: Double, _ destination: Double) {
        func all(_ position: Double) -> [Double] { (0..<4).map { SidebarSwipeSession.highlight(of: $0, at: position, count: 4) } }
        #expect(all(1 + progress) == [0, source, destination, 0])
        #expect(all(2 - progress) == [0, destination, source, 0], "the same the other way")
        #expect(all(-progress) == [1, 0, 0, 0] && all(3 + progress) == [0, 0, 0, 1], "past an end, all of it stays")
    }

    @Test func ordinaryDragsStayUnderTheFingers() {
        var session = SidebarSwipeSession()
        session.move(dx: 0, dy: 0, time: 0, position: 200)
        for step in 1...20 {
            // 600 points per second, above a flick's speed.
            session.move(dx: 5, dy: 0, time: Double(step) / 120, position: 200)
            guard session.axis == .horizontal else { continue }
            let x = session.shownPosition(width: 200, count: 3, page: 1)
            if step > 3 { #expect(abs(x - 200 - Double(step) * 5) < 0.001) }
        }
    }

    @Test(arguments: [1.0, -1.0]) func aBurstIsHeldBackOnScreenButCountsInFull(_ sign: Double) {
        var session = SidebarSwipeSession()
        for step in -9...0 { session.move(dx: 0.1, dy: 0, time: Double(step) / 10, position: 200) }
        session.move(dx: sign * 5_000, dy: 0, time: 0.008, position: 200)
        let shown = session.shownPosition(width: 200, count: 3, page: 1)
        #expect(abs(shown - 200) > 2 && abs(shown - 200) < 60)
        // Events stamped together bring no time, so no distance either.
        session.move(dx: sign * 100, dy: 0, time: 0.008, position: 200)
        #expect(session.shownPosition(width: 200, count: 3, page: 1) == shown)
        #expect(session.finish(from: 1, width: 200, count: 3, time: 0.01, cancelled: false) == (sign > 0 ? 2 : 0))
    }
}
