#if os(macOS)
import AppKit
import AppLogic
import MacTheme
import Testing
@testable import AppUI

/// The rail's highlight, read from its layers while a trackpad gesture goes through the real sidebar
/// swipe. The panel is transparent and never takes the keyboard.
@MainActor
@Suite(.serialized) struct RailSwipeHighlightTests {
    private final class Wheel: NSEvent {
        var dx: CGFloat = 0, step: NSEvent.Phase = .changed, at: TimeInterval = 0
        override var type: NSEvent.EventType { .scrollWheel }
        override var scrollingDeltaX: CGFloat { dx }
        override var scrollingDeltaY: CGFloat { 0 }
        override var phase: NSEvent.Phase { step }
        override var momentumPhase: NSEvent.Phase { [] }
        override var hasPreciseScrollingDeltas: Bool { true }
        override var timestamp: TimeInterval { at }
    }

    @MainActor private final class Stage {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 260, height: 500), styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        let rail = MediaRailView(frame: NSRect(x: 0, y: 0, width: 60, height: 500))
        let scroll = Sidebar.PinnedScrollView(frame: NSRect(x: 0, y: 0, width: 200, height: 500))
        let swipe = SidebarSectionSwipe()
        var selected: [SidebarItem] = []
        var time = 100.0
        var sections: [SidebarItem] { rail.sections }

        init() {
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            let root = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 500))
            root.wantsLayer = true
            panel.contentView = root
            let container = NSView(frame: NSRect(x: 60, y: 0, width: 200, height: 500))
            container.wantsLayer = true
            root.addSubview(rail)
            root.addSubview(container)
            container.addSubview(scroll)
            scroll.makePeek = { _ in Sidebar.PinnedScrollView(frame: .zero) }
            rail.show(sections[0])
            rail.onSelect = { [weak self] item in
                guard let self else { return }
                self.selected.append(item)
                self.rail.show(item)
                self.swipe.listDidReload(item)
            }
            MediaRailDropBridge.shared.railView = rail
            panel.orderFrontRegardless()
            root.layoutSubtreeIfNeeded()
            CATransaction.flush()
        }
        func close() { swipe.detach(); panel.close() }

        private var clock: CFTimeInterval = 1
        /// The layers' time only goes on by hand, so that a busy machine can't skip the animation.
        func holdClock() { panel.contentView!.layer!.speed = 0; advance(0) }
        func advance(_ seconds: Double) {
            CATransaction.flush()
            clock += seconds
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            panel.contentView!.layer!.timeOffset = clock
            CATransaction.commit()
            CATransaction.flush()
        }
        func releaseClock() {
            let layer = panel.contentView!.layer!
            (layer.speed, layer.timeOffset) = (1, 0)
            layer.beginTime = 0
            CATransaction.flush()
        }
        /// Until the buttons have their highlight back.
        func land() async throws {
            for _ in 0..<200 where buttons.contains(where: { $0.swipeWeight != nil }) { try await Task.sleep(nanoseconds: 25_000_000) }
        }

        /// `pages` forward, as the fingers' travel.
        func send(_ pages: Double, _ phase: NSEvent.Phase = .changed, after: Double = 0.1) {
            time += after
            let event = Wheel()
            (event.dx, event.step, event.at) = (-pages * 200, phase, time)
            _ = swipe.handle(event, in: scroll)
        }
        var buttons: [RailButton] { sections.compactMap { item in rail.subviews.compactMap { $0 as? RailButton }.first { $0.item == item } } }
        /// What the plates show now; the lit glyphs must show the same.
        func seen() -> [Double] {
            buttons.map { button in
                let values = button.swipeLayers.map { Double(($0.presentation() ?? $0).opacity) }
                #expect(values.count == 2 && abs(values[0] - values[1]) < 0.02)
                return values[0]
            }
        }
        func model() -> [Double] { buttons.map { Double($0.swipeLayers[0].opacity) } }
        /// Where the page really is on screen, in pages from the first one.
        func page() -> Double {
            let layer = scroll.layer!
            return -Double((layer.presentation() ?? layer).sublayerTransform.m41) / 200
        }
    }

    private func close(_ a: [Double], _ b: [Double], _ tolerance: Double = 0.001) -> Bool {
        zip(a, b).allSatisfy { abs($0 - $1) <= tolerance }
    }

    @Test func eachEventSetsTheIntensitiesOfThePagesShown() {
        let stage = Stage()
        defer { stage.close() }
        stage.send(0, .began)
        var travel = 0.0
        // Out by quarters, then back over the same ones.
        for p in [0.25, 0.5, 0.75, 1, 0.75, 0.5, 0.25, 0] {
            stage.send(p - travel)
            travel = p
            #expect(close(Array(stage.model().prefix(3)), [1 - p, p, 0]), "\(p): \(stage.model())")
            #expect(stage.buttons.allSatisfy { $0.swipeLayers.allSatisfy { $0.animation(forKey: RailButton.swipeKey) == nil } }, "no delay")
            #expect(stage.buttons.allSatisfy { ($0.layer?.backgroundColor?.alpha ?? 0) == 0 }, "no other plate under them")
        }
        #expect(stage.selected.isEmpty)
    }

    /// Plays the spring by hand, comparing the highlight with the page really on screen at each step.
    private func watch(_ stage: Stage, steps: Int, every seconds: Double = 0.01) -> [[Double]] {
        (0..<steps).map { _ in
            stage.advance(seconds)
            let seen = stage.seen(), page = stage.page()
            let expected = seen.indices.map { SidebarSwipeSession.highlight(of: $0, at: page, count: seen.count) }
            #expect(close(seen, expected, 0.02), "\(seen) for the page at \(page)")
            #expect(seen.filter { $0 > 0.005 }.count <= 2, "\(seen)")
            #expect(abs(seen.reduce(0, +) - 1) < 0.02, "\(seen)")
            return seen
        }
    }

    @Test func aFlickGoesOnFromWhatIsSeenAndCanBeCaughtAndTurnedBack() async throws {
        let stage = Stage()
        defer { stage.close() }
        stage.holdClock()
        stage.send(0, .began)
        stage.send(0.1, after: 0.01)
        stage.send(0.1, after: 0.01)
        #expect(close(Array(stage.model().prefix(3)), [0.8, 0.2, 0]))
        stage.send(0, .ended, after: 0.01)
        let first = try #require(stage.buttons[1].swipeLayers[0].animation(forKey: RailButton.swipeKey) as? CAKeyframeAnimation)
        #expect(first.duration > 0.2 && first.duration <= 0.35, "quick, but long enough to see")
        stage.advance(0)
        #expect(close(Array(stage.seen().prefix(3)), [0.8, 0.2, 0], 0.01), "from the level on screen")
        let flight = watch(stage, steps: 8)
        #expect(flight.filter { $0[1] > 0.25 && $0[1] < 0.95 }.count >= 5, "the flick is seen passing")

        // Caught in flight: the first event changes it only by its own travel.
        let before = stage.seen()
        #expect(before[0] > 0.02 && before[1] > 0.5)
        stage.send(0, .began, after: 0.06)
        #expect(close(stage.seen(), before))
        stage.send(-0.04, after: 0.01)
        #expect(close(stage.model(), before, 0.05), "\(before) then \(stage.model())")
        stage.send(-0.1, after: 0.01)
        stage.send(-0.1, after: 0.01)
        let turned = stage.model()
        stage.send(0, .ended, after: 0.01)
        stage.advance(0)
        #expect(close(stage.seen(), turned, 0.01))
        let back = watch(stage, steps: 20)
        #expect(back.last![0] > 0.9)
        #expect(stage.selected.isEmpty, "the section waits for the page to land")
        stage.releaseClock()
        try await stage.land()
        #expect(stage.selected.isEmpty && stage.buttons[0].isCurrent)
        #expect(stage.buttons.allSatisfy { $0.swipeWeight == nil }, "the buttons have taken over")
        #expect((stage.buttons[0].layer?.backgroundColor?.alpha ?? 0) > 0)
    }

    @Test func quickFlicksCrossSeveralPagesWithTwoHighlightsAtMost() async throws {
        let stage = Stage()
        defer { stage.close() }
        stage.holdClock()
        for _ in 0..<3 {
            stage.send(0, .began, after: 0.02)
            stage.send(0.1, after: 0.01)
            stage.send(0.12, after: 0.01)
            stage.send(0, .ended, after: 0.005)
            _ = watch(stage, steps: 4)
        }
        _ = watch(stage, steps: 25)
        stage.releaseClock()
        try await stage.land()
        #expect(stage.selected == [stage.sections[3]])
        #expect(stage.buttons[3].isCurrent && stage.buttons.allSatisfy { $0.swipeWeight == nil })
    }

    @Test func theSampledSpringIsTheStripsOwn() {
        let path = SidebarSwipeStyle.springPath(from: 0.2, to: 2, damping: SidebarSwipeStyle.pageSpringDamping,
                                                stiffness: SidebarSwipeStyle.pageSpringStiffness, duration: 0.35)
        #expect(path.first?.position == 0.2 && path.last?.position == 2 && path.last?.time == 1)
        #expect(path.contains { $0.position == 1 }, "the page passed is seen alone")
        #expect(zip(path, path.dropFirst()).allSatisfy { $0.time < $1.time && $0.position <= $1.position }, "never back")
    }

    @Test func refreshingTheDropTargetDoesNotCutTheLeavingPlate() {
        let button = RailButton(title: "", target: nil, action: nil)
        button.isCurrent = true
        button.isCurrent = false
        #expect(button.layer?.animation(forKey: "plateFade") != nil)
        button.isDropTarget = false
        #expect(button.layer?.animation(forKey: "plateFade") != nil)
        button.isDropTarget = true
        #expect(button.layer?.animation(forKey: "plateFade") == nil)
    }
}
#endif
