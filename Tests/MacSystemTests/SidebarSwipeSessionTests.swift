#if os(macOS)
import AppKit
import AppLogic
import Testing
@testable import AppUI

@MainActor
@Suite struct SidebarSwipeSessionTests {
    @Test func playlistMoveCannotSkipSectionHandoff() {
        let coordinator = Sidebar.Coordinator()
        coordinator.skipNextReload = true
        #expect(coordinator.needsReload(key: ["Podcasts"], media: .podcasts))
        #expect(coordinator.media == .podcasts)
        #expect(!coordinator.skipNextReload)
        #expect(!coordinator.needsReload(key: ["Podcasts"], media: .podcasts))
        coordinator.skipNextReload = true
        #expect(!coordinator.needsReload(key: ["reordered"], media: .podcasts))
        #expect(!coordinator.skipNextReload)
        #expect(coordinator.needsReload(key: ["updated"], media: .podcasts))
    }

    @Test func overlappingPreviewCannotInterceptClicks() throws {
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 300))
        let owner = Sidebar.PinnedScrollView(frame: host.bounds)
        host.addSubview(owner)
        let point = NSPoint(x: 50, y: 60)
        let original = try #require(host.hitTest(point))
        let preview = Sidebar.PinnedScrollView(frame: host.bounds)
        preview.scrollOwner = owner
        host.addSubview(preview, positioned: .above, relativeTo: owner)
        #expect(preview.hitTest(point) == nil)
        #expect(host.hitTest(point) === original)
    }

    private func wheel(phase: CGScrollPhase? = nil, momentum: CGMomentumScrollPhase = .none) throws -> NSEvent {
        let cg = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                      wheel1: 1, wheel2: 10, wheel3: 0))
        cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase?.rawValue ?? 0))
        cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: Int64(momentum.rawValue))
        return try #require(NSEvent(cgEvent: cg))
    }

    @Test func momentumFollowsTheGestureAxisAndNewTouchesTakeOver() throws {
        var session = SidebarSwipeSession()
        session.move(dx: 12, dy: 0, time: 0, position: 0)
        for phase in [CGScrollPhase.ended, .cancelled] {
            let end = try wheel(phase: phase, momentum: .begin)
            #expect(SidebarSectionSwipe.route(end, session: session) == .finishWithoutDelta)
        }
        _ = session.finish(from: 0, width: 200, count: 3, time: 0.01, cancelled: false)
        let horizontal = session
        session.begin()
        session.move(dx: 0, dy: 10, time: 1, position: 0)
        _ = session.finish(from: 0, width: 200, count: 3, time: 1.01, cancelled: false)
        let continuing = try #require(CGMomentumScrollPhase(rawValue: 2))
        for phase in [CGMomentumScrollPhase.begin, continuing, .end] {
            let event = try wheel(momentum: phase)
            #expect(!event.momentumPhase.isEmpty)
            #expect(SidebarSectionSwipe.route(event, session: horizontal) == .consume)
            #expect(SidebarSectionSwipe.route(event, session: session) == .list)
        }
        for phase in [CGScrollPhase.mayBegin, .began] {
            let next = try wheel(phase: phase, momentum: .end)
            #expect(SidebarSectionSwipe.route(next, session: horizontal) == .gesture)
        }
        let plain = try wheel()
        #expect(SidebarSectionSwipe.route(plain, session: horizontal) == .list)
    }

    @Test func horizontalDeltaRespectsSystemScrollingDirection() throws {
        final class StubWheelEvent: NSEvent {
            private let stubDeltaX: CGFloat
            private let stubInverted: Bool

            init(deltaX: CGFloat, inverted: Bool) {
                self.stubDeltaX = deltaX
                self.stubInverted = inverted
                super.init()
            }

            @available(*, unavailable)
            required init?(coder: NSCoder) { fatalError() }

            override var scrollingDeltaX: CGFloat { stubDeltaX }
            override var isDirectionInvertedFromDevice: Bool { stubInverted }
        }

        // The same physical swipe to the right, as AppKit reports it under each setting.
        // Off: a negative delta, toward the next section. On: positive, toward the previous one.
        for (deltaX, inverted, expected) in [(-120.0, false, 2), (120.0, true, 0)] {
            let event = StubWheelEvent(deltaX: deltaX, inverted: inverted)
            var session = SidebarSwipeSession()
            session.move(dx: SidebarSectionSwipe.horizontalDelta(for: event), dy: 0, time: 0, position: 200)
            #expect(session.finish(from: 1, width: 200, count: 3, time: 0, cancelled: false) == expected)
        }

        // Also verify with a CGEvent-backed NSEvent.
        let cgEvent = try wheel(phase: .changed)
        #expect(SidebarSectionSwipe.horizontalDelta(for: cgEvent) == -Double(cgEvent.scrollingDeltaX))
    }
}
#endif
