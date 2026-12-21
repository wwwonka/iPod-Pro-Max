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
            rail.swipeHighlight.reduceMotion = { false }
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
        /// How lit each glyph is now.
        func seen() -> [Double] { buttons.map { let l = $0.swipeGlyph.layer!; return Double((l.presentation() ?? l).opacity) } }
        func model() -> [Double] { buttons.map { Double($0.swipeGlyph.alphaValue) } }
        /// Where the plate is now, in buttons from the first one: 0.5 is half way between two icons' centers.
        func plateAt(model: Bool = false) -> Double {
            guard let plate = rail.swipeHighlight.plate else { return .nan }
            let y = Double((model ? plate : plate.presentation() ?? plate).position.y)
            let centers = buttons.map { Double($0.frame.midY) }
            for index in 0..<(centers.count - 1) where y <= centers[index] + 0.01 && y >= centers[index + 1] - 0.01 {
                return Double(index) + (centers[index] - y) / (centers[index] - centers[index + 1])
            }
            return .nan
        }
        /// Every rectangle drawn in the rail, travelling or a button's own.
        var plates: Int {
            (rail.layer?.sublayers ?? []).filter { $0 === rail.swipeHighlight.plate }.count
                + buttons.filter { ($0.layer?.backgroundColor?.alpha ?? 0) > 0 || $0.swipePlate.opacity > 0 }.count
        }
        /// Where the page really is on screen, in pages from the first one.
        func page() -> Double {
            let layer = scroll.layer!
            return -Double((layer.presentation() ?? layer).sublayerTransform.m41) / 200
        }
    }

    private func close(_ a: [Double], _ b: [Double], _ tolerance: Double = 0.001) -> Bool {
        zip(a, b).allSatisfy { abs($0 - $1) <= tolerance }
    }

    @Test func eachEventPlacesThePlateAndSharesTheTintAsThePagesShown() {
        let stage = Stage()
        defer { stage.close() }
        stage.send(0, .began)
        var travel = 0.0
        let places = stage.buttons.map(\.frame)
        // Out by quarters, then back over the same ones.
        for p in [0.25, 0.5, 0.75, 1, 0.75, 0.5, 0.25, 0] {
            for _ in 0..<5 { stage.send((p - travel) / 5, after: 0.02) }
            travel = p
            #expect(close(Array(stage.model().prefix(3)), [1 - p, p, 0]), "tint at \(p): \(stage.model())")
            #expect(abs(stage.plateAt(model: true) - p) < 0.001, "plate at \(p): \(stage.plateAt(model: true))")
            #expect(stage.plates == 1, "one rectangle only")
            #expect(stage.buttons.map(\.frame) == places && stage.buttons.allSatisfy { $0.swipeGlyph.frame == $0.bounds }, "the glyphs stay")
            #expect(stage.rail.swipeHighlight.plate?.animationKeys() == nil)
            #expect(stage.buttons.allSatisfy { $0.swipeGlyph.layer?.animation(forKey: RailButton.swipeKey) == nil }, "no delay")
        }
        #expect(stage.selected.isEmpty)
    }

    /// The title rolls for a click on the rail, never for a swipe, even one begun just after a click.
    @Test func aSwipeNeverRollsTheTitle() async {
        let stage = Stage(), list = TitledList()
        defer { SectionTitleRollMac.cancel(); stage.close(); list.close() }
        let select = stage.rail.onSelect
        var landed: CheckedContinuation<Void, Never>?
        stage.rail.onSelect = { item in
            select(item)
            list.show(item.title)
            landed?.resume()
            landed = nil
        }
        stage.buttons[1].performClick(nil)
        #expect(stage.selected == [stage.sections[1]] && list.label?.stringValue == stage.sections[1].title)
        #expect(list.box != nil, "a click rolls")

        SectionTitleRollMac.pending = .roll(upward: true)
        stage.send(0, .began)
        for _ in 0..<6 { stage.send(0.1, after: 0.02) }
        #expect(list.box == nil && SectionTitleRollMac.pending == .none, "the strip moves the title itself")
        // The page lands, and selects its section by itself.
        await withCheckedContinuation { landed = $0; stage.send(0, .ended, after: 0.01) }
        #expect(stage.selected.last == stage.sections[2] && list.label?.stringValue == stage.sections[2].title)
        #expect(list.box == nil && list.label?.isHidden == false)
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
            #expect(abs(stage.plateAt() - page) < 0.02, "plate at \(stage.plateAt()) for the page at \(page)")
            #expect(stage.plates == 1)
            return seen
        }
    }

    @Test func aFlickGoesOnFromWhatIsSeenAndCanBeCaughtAndTurnedBack() async throws {
        let stage = Stage()
        defer { stage.close() }
        stage.holdClock()
        stage.send(0, .began)
        stage.send(0.1, after: 0.025)
        stage.send(0.1, after: 0.025)
        #expect(close(Array(stage.model().prefix(3)), [0.8, 0.2, 0]))
        stage.send(0, .ended, after: 0.01)
        let first = try #require(stage.buttons[1].swipeGlyph.layer?.animation(forKey: RailButton.swipeKey) as? CAKeyframeAnimation)
        #expect(first.duration > 0.2 && first.duration <= 0.35, "quick, but long enough to see")
        stage.advance(0)
        #expect(close(Array(stage.seen().prefix(3)), [0.8, 0.2, 0], 0.01), "from the level on screen")
        #expect(abs(stage.plateAt() - 0.2) < 0.01, "from the place on screen")
        let flight = watch(stage, steps: 8)
        #expect(flight.filter { $0[1] > 0.25 && $0[1] < 0.95 }.count >= 5, "the flick is seen passing")

        // Caught in flight: the first event changes it only by its own travel.
        let before = stage.seen(), place = stage.plateAt()
        #expect(before[0] > 0.02 && before[1] > 0.5)
        stage.send(0, .began, after: 0.06)
        #expect(close(stage.seen(), before))
        stage.send(-0.04, after: 0.01)
        #expect(abs(stage.plateAt(model: true) - place) < 0.05)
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
        #expect(stage.rail.swipeHighlight.plate == nil && stage.plates == 1)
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

    /// `events` of one gesture, as (pages, seconds since the last one).
    @Test(arguments: [[(40.0, 0.008)], [(0.3, 0.004), (0.5, 0.004), (0.4, 0.004)], [(0.5, 0), (0.6, 0)]])
    func aBurstIsSeenPassingThenLands(_ events: [(Double, Double)]) async throws {
        let stage = Stage()
        defer { stage.close() }
        stage.holdClock()
        stage.send(0, .began)
        for (pages, seconds) in events {
            stage.send(pages, after: seconds)
            #expect(stage.model()[0] > 0.6, "not there at once: \(stage.model())")
            #expect(abs(stage.plateAt(model: true) - stage.model()[1]) < 0.001)
        }
        let released = stage.plateAt(model: true)
        stage.send(0, .ended, after: 0.004)
        stage.advance(0)
        #expect(abs(stage.plateAt() - released) < 0.01, "from what is seen")
        let flight = watch(stage, steps: 33)
        #expect(flight.filter { $0[1] > 0.1 && $0[1] < 0.9 }.count >= 8, "several frames in between")
        #expect(zip(flight, flight.dropFirst()).allSatisfy { $1[1] - $0[1] < 0.2 }, "no jump")
        #expect(flight.last![1] > 0.98 && stage.selected.isEmpty)
        stage.releaseClock()
        try await stage.land()
        #expect(stage.selected == [stage.sections[1]] && stage.buttons[1].isCurrent && stage.plates == 1)
    }

    @Test func aBurstTurnedBackAnswersAtOnce() {
        let stage = Stage()
        defer { stage.close() }
        stage.holdClock()
        stage.send(0, .began)
        stage.send(0.9, after: 0.01)
        let place = stage.plateAt(model: true)
        stage.send(-1.0, after: 0.01)
        #expect(stage.plateAt(model: true) < place)
        stage.send(0, .ended, after: 0.2)
        #expect(watch(stage, steps: 30).last![0] > 0.98 && stage.selected.isEmpty)
    }

    @Test func aSmallSlowSwipePreviewsThenSpringsBack() async throws {
        let stage = Stage()
        defer { stage.close() }
        stage.holdClock()
        stage.send(0, .began)
        for step in 1...16 {
            stage.send(0.02, after: 1.0 / 60)
            guard step > 1 else { continue } // The axis isn't known yet.
            #expect(abs(stage.plateAt(model: true) - Double(step) * 0.02) < 0.001, "under the fingers")
        }
        stage.send(0, .ended, after: 0.01)
        let back = watch(stage, steps: 33)
        #expect(back.filter { $0[1] > 0.02 && $0[1] < 0.31 }.count >= 8, "seen going back")
        stage.releaseClock()
        try await stage.land()
        #expect(stage.selected.isEmpty && stage.buttons[0].isCurrent && stage.plates == 1)
    }

    @Test func cancellingTakesThePlateBackFromWhereItIs() {
        let stage = Stage()
        defer { stage.close() }
        stage.holdClock()
        stage.send(0, .began)
        for _ in 0..<9 { stage.send(0.05, after: 0.02) }
        stage.send(0, .cancelled)
        stage.advance(0)
        #expect(abs(stage.plateAt() - 0.45) < 0.01 && close(Array(stage.seen().prefix(2)), [0.55, 0.45], 0.01))
        #expect(watch(stage, steps: 20).last![0] > 0.9)
        #expect(stage.selected.isEmpty)
    }

    @Test func withReduceMotionNothingTravels() {
        let stage = Stage()
        defer { stage.close() }
        stage.rail.swipeHighlight.reduceMotion = { true }
        stage.send(0, .began)
        for _ in 0..<5 { stage.send(0.05, after: 0.02) }
        #expect(stage.rail.swipeHighlight.plate == nil)
        #expect(close(Array(stage.model().prefix(3)), [0.75, 0.25, 0]))
        #expect(close(stage.buttons.map { Double($0.swipePlate.opacity) }, stage.model()), "each plate fades in place")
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
