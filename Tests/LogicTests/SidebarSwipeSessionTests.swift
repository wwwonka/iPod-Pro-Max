import Testing
@testable import AppLogic

@Suite struct SidebarSwipeSessionTests {
    @Test func axisLocksOnClearHorizontalOrVerticalMovement() {
        var session = SidebarSwipeSession()
        let tiny = session.trackAxis(absDeltaX: 3, absDeltaY: 1)
        #expect(tiny.axis == .undecided && !tiny.becameHorizontal)

        let horizontal = session.trackAxis(absDeltaX: 4, absDeltaY: 0)
        #expect(horizontal.axis == .horizontal && horizontal.becameHorizontal)

        var verticalSession = SidebarSwipeSession()
        let vertical = verticalSession.trackAxis(absDeltaX: 2, absDeltaY: 5)
        #expect(vertical.axis == .vertical && !vertical.becameHorizontal)
    }

    @Test func offsetAndRubberBandBehaveAtEndsAndMiddle() {
        var session = SidebarSwipeSession()
        session.addTravel(100)
        #expect(session.step == 1)
        #expect(session.offset(width: 200, hasTarget: true) == 85)

        // With no target, offset is bounded by the rubber band maximum.
        let band = session.offset(width: 200, hasTarget: false)
        #expect(band > 0 && band < SidebarSwipeSession.rubberBandMax)
    }

    @Test func releaseSnapChecksShareOrFlickAndMatchingDirection() {
        var session = SidebarSwipeSession()
        #expect(session.shouldSnap(offset: 60, width: 200, direction: 1, hasTarget: true))
        #expect(!session.shouldSnap(offset: 20, width: 200, direction: 1, hasTarget: true))
        #expect(!session.shouldSnap(offset: 60, width: 200, direction: 1, hasTarget: false))
        #expect(!session.shouldSnap(offset: -60, width: 200, direction: 1, hasTarget: true))

        // A flick past half flickSpeed snaps even with small offset.
        session.addTravel(7)
        #expect(session.shouldSnap(offset: 10, width: 200, direction: 1, hasTarget: true))
    }

    @Test func beginResumesInterruptedSwipeUnlessSwapping() {
        var session = SidebarSwipeSession()
        session.begin(currentOffset: 85, isSwapping: false)
        #expect(abs(session.travel - 100) < 0.001)
        session.begin(currentOffset: 85, isSwapping: true)
        #expect(session.travel == 0)
    }
}
