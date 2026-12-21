import AppKit
import AppLogic
@testable import AppUI
import MacTheme
import Testing

@MainActor
@Suite(.serialized) struct SectionTitleRollTests {
    private typealias Style = SectionTitleRollStyle

    private func stage() throws -> (window: NSWindow, host: NSView, label: NSTextField) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.orderFront(nil)
        let host = try #require(window.contentView)
        return (window, host, title("Podcasts", in: host))
    }

    private func title(_ text: String, in host: NSView) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 19, weight: .bold)
        label.frame = NSRect(x: 10, y: 40, width: 200, height: 24)
        host.addSubview(label)
        return label
    }

    private func group(on view: NSView) -> CAAnimationGroup? {
        view.layer?.animation(forKey: SectionTitleRollMac.animationKey) as? CAAnimationGroup
    }

    private func animation(_ keyPath: String, on view: NSView) -> CABasicAnimation? {
        group(on: view)?.animations?.compactMap { $0 as? CABasicAnimation }.first { $0.keyPath == keyPath }
    }

    /// Time by hand: `body` gets what waits for a delay, and for the end of each roll. No test here
    /// suspends, so nothing else runs while the real clock is away.
    private func byHand(_ body: (Hand) throws -> Void) rethrows {
        let (after, whenAnimationsEnd) = (SectionTitleRollMac.after, SectionTitleRollMac.whenAnimationsEnd)
        let hand = Hand()
        SectionTitleRollMac.after = { hand.delays.append(($0, $1)) }
        SectionTitleRollMac.whenAnimationsEnd = { hand.ends.append($0) }
        defer {
            SectionTitleRollMac.cancel()
            (SectionTitleRollMac.after, SectionTitleRollMac.whenAnimationsEnd) = (after, whenAnimationsEnd)
        }
        try body(hand)
    }

    @MainActor private final class Hand {
        var delays: [(seconds: Double, work: @MainActor () -> Void)] = []
        var ends: [@MainActor () -> Void] = []
    }

    @Test(arguments: [true, false]) func theTitlesRollInTheRailsDirection(upward: Bool) throws {
        let (window, host, label) = try stage()
        defer { SectionTitleRollMac.cancel(); window.close() }
        let box = SectionTitleRollMac.play(.roll(upward: upward), from: "Music", over: label, in: host)
        #expect(box.clipsToBounds && box.bounds.height == label.frame.height && label.isHidden)
        let distance = box.bounds.height * Style.travel * (upward ? -1 : 1)
        let out = try #require(animation("transform", on: box.subviews[0]))
        let into = try #require(animation("transform", on: box.subviews[1]))
        for (view, animation, start, end) in [(box.subviews[0], out, 0, distance), (box.subviews[1], into, -distance, 0)] {
            let layer = try #require(view.layer)
            for (value, y) in [(animation.fromValue, start), (animation.toValue, end)] {
                let pose = try #require(value as? CATransform3D)
                #expect(abs(pose.m11 - (y == 0 ? 1 : Style.farScale)) < 0.0001 && pose.m11 == pose.m22)
                // The leading edge's middle moves vertically only.
                let edge = CGPoint(x: -layer.anchorPoint.x * layer.bounds.width, y: (0.5 - layer.anchorPoint.y) * layer.bounds.height)
                let moved = edge.applying(CATransform3DGetAffineTransform(pose))
                #expect(abs(moved.x - edge.x) < 0.001 && abs(moved.y - edge.y - y) < 0.001)
            }
        }
        #expect(out.duration == Style.leaving.moveDuration && into.duration == Style.entering.moveDuration)
        #expect(out.beginTime == 0 && into.beginTime == Style.entering.delay)
        #expect(box.subviews.allSatisfy { group(on: $0)?.beginTime == 0 }, "starts with the frame shown, not with the click")
        #expect(animation("opacity", on: box.subviews[0])?.duration == Style.leaving.fadeDuration)
        #expect(animation("opacity", on: box.subviews[1])?.duration == Style.entering.fadeDuration)
    }

    @Test func reduceMotionOnlyCrossFades() throws {
        let (window, host, label) = try stage()
        defer { SectionTitleRollMac.cancel(); window.close() }
        let transition = SectionTitleTransition.choose(byRailClick: true, from: 0, to: 1, reduceMotion: true)
        let box = SectionTitleRollMac.play(transition, from: "Music", over: label, in: host)
        #expect(Style.reducedFade.fadeDuration == 0.15)
        for view in box.subviews {
            #expect(group(on: view)?.animations?.count == 1, "neither movement nor scale")
            #expect(animation("opacity", on: view)?.duration == Style.reducedFade.fadeDuration)
        }
    }

    @Test func aQuickSecondClickReplacesTheRoll() throws {
        let (window, host, first) = try stage()
        defer { window.close() }
        try byHand { hand in
            let firstBox = SectionTitleRollMac.play(.roll(upward: true), from: "Music", over: first, in: host)
            // The same label again, as when the list reuses the title's cell.
            let secondBox = SectionTitleRollMac.play(.roll(upward: true), from: "Podcasts", over: first, in: host)
            #expect(firstBox.superview == nil && secondBox.superview === host, "one box at a time")
            // The first roll completes too, once its layers are gone: it must leave the second alone.
            try #require(hand.ends.count == 2)
            hand.ends[0]()
            #expect(first.isHidden && secondBox.superview === host, "the title never shows under a running roll")
            // Another label: the first one must not stay hidden.
            let other = title("Videos", in: host)
            let thirdBox = SectionTitleRollMac.play(.roll(upward: false), from: "Audiobooks", over: other, in: host)
            #expect(secondBox.superview == nil && !first.isHidden && other.isHidden)
            try #require(hand.ends.count == 3)
            hand.ends[2]()
            #expect(thirdBox.superview == nil && !other.isHidden)
        }
    }

    @Test func theRollStaysUnderThePlayerHeader() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { SectionTitleRollMac.cancel(); window.close() }
        let chrome = MacChrome.installHeaderForTesting(on: window, model: AppModel.shared)
        let host = try #require(window.contentView), header = try #require(chrome.playerHeader)
        let box = SectionTitleRollMac.play(.roll(upward: true), from: "Music", over: title("Podcasts", in: host), in: host)
        let boxIndex = try #require(host.subviews.firstIndex(of: box)), headerIndex = try #require(host.subviews.firstIndex(of: header))
        // Above it, laying the header out during a roll would never end.
        #expect(boxIndex + 1 == headerIndex)
        if boxIndex < headerIndex { chrome.layoutPlayerHeader() }
        #expect(box.superview === host)
    }

    @Test func theTitleKeepsTheOpacityOfAnInactiveWindow() throws {
        let (window, host, label) = try stage()
        defer { window.close() }
        try byHand { hand in
            label.alphaValue = 0.45
            let box = SectionTitleRollMac.play(.roll(upward: true), from: "Music", over: label, in: host)
            #expect(abs(box.alphaValue - 0.45) < 0.001)
            try #require(hand.ends.count == 1)
            hand.ends[0]()
            #expect(!label.isHidden && abs(label.alphaValue - 0.45) < 0.001)
        }
    }

    @Test func anEarlierClicksTimeoutSparesTheNextClick() throws {
        try byHand { hand in
            SectionTitleRollMac.pending = .roll(upward: true)
            SectionTitleRollMac.pending = .roll(upward: false)
            try #require(hand.delays.map(\.seconds) == [SectionTitleRollMac.pendingTimeout, SectionTitleRollMac.pendingTimeout])
            hand.delays[0].work()
            #expect(SectionTitleRollMac.pending == .roll(upward: false))
            hand.delays[1].work()
            #expect(SectionTitleRollMac.pending == .none, "its reload never came")
        }
    }

    // MARK: The real list

    @Test func aClickRollsTheRealListsTitle() throws {
        let list = TitledList()
        defer { list.close() }
        try byHand { hand in
            SectionTitleRollMac.pending = .roll(upward: true)
            list.show("Podcasts")
            #expect(list.box != nil && list.label?.isHidden == true && SectionTitleRollMac.pending == .none)
            // A click made during the roll keeps its own when the first one ends.
            SectionTitleRollMac.pending = .roll(upward: false)
            try #require(hand.ends.count == 1)
            hand.ends[0]()
            #expect(list.box == nil && list.label?.isHidden == false)
            #expect(SectionTitleRollMac.pending == .roll(upward: false))
            list.show("Music")
            #expect(list.box != nil)
        }
    }

    enum Closed: CaseIterable { case hidden, noWidth, closedInChrome, unavailable, sliding }

    @Test(arguments: Closed.allCases) func aClosedSidebarNeverRolls(_ closed: Closed) {
        let list = TitledList(), chrome = MacChrome.shared
        let (sidebar, animating) = (chrome.sidebar, chrome.isAnimatingSidebar)
        defer { (chrome.sidebar, chrome.isAnimatingSidebar) = (sidebar, animating); list.close() }
        byHand { _ in
            switch closed {
            case .hidden: list.pane.isHidden = true
            case .noWidth: list.pane.clipsToBounds = true; list.pane.frame.size.width = 0
            case .closedInChrome: chrome.sidebar.isOpen = false
            case .unavailable: chrome.sidebar.isAvailable = false
            case .sliding: chrome.isAnimatingSidebar = true
            }
            SectionTitleRollMac.pending = .roll(upward: true)
            list.show("Podcasts")
            #expect(list.box == nil && list.label?.isHidden != true)
            #expect(SectionTitleRollMac.pending == .none, "nor once it opens again")
        }
    }

    @Test func cancellingEndsTheRollAndForgetsTheClick() {
        let list = TitledList()
        defer { list.close() }
        byHand { _ in
            SectionTitleRollMac.pending = .roll(upward: true)
            list.show("Podcasts")
            SectionTitleRollMac.pending = .roll(upward: false)
            SectionTitleRollMac.cancel()
            #expect(list.box == nil && list.label?.isHidden == false && SectionTitleRollMac.pending == .none)
            list.show("Music")
            #expect(list.box == nil)
        }
    }

    @Test func scrollingTheListEndsTheRoll() throws {
        let list = TitledList()
        defer { list.close() }
        try byHand { _ in
            SectionTitleRollMac.pending = .roll(upward: true)
            list.show("Podcasts")
            func wheel(_ dy: Int32) throws -> NSEvent {
                try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: dy, wheel2: 0, wheel3: 0)
                    .flatMap(NSEvent.init(cgEvent:)))
            }
            list.scroll.scrollWheel(with: try wheel(0))
            #expect(list.box != nil, "nothing moved")
            list.scroll.scrollWheel(with: try wheel(-10))
            #expect(list.box == nil && list.label?.isHidden == false)
        }
    }
}

/// The sidebar's real list in a window, its rows rebuilt as the app does.
@MainActor final class TitledList {
    let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 260, height: 400), styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: false)
    let pane = NSView(frame: NSRect(x: 60, y: 0, width: 200, height: 400))
    let coordinator = Sidebar.Coordinator()
    let scroll: Sidebar.PinnedScrollView
    var outline: NSOutlineView { scroll.documentView as! NSOutlineView }

    init() {
        scroll = Sidebar.makeList(coordinator: coordinator)
        coordinator.outline = outline
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView?.addSubview(pane)
        scroll.frame = pane.bounds
        pane.addSubview(scroll)
        window.orderFrontRegardless()
        show("Music")
        window.contentView?.layoutSubtreeIfNeeded()
    }

    func show(_ title: String) {
        let node = Sidebar.Node(title: title, children: [Sidebar.Node(title: "Row", item: .podcasts)])
        node.isMain = true
        Sidebar.reload(outline, with: [node], coordinator: coordinator) {}
    }

    var label: NSTextField? { SectionTitleRollMac.headerLabel(in: outline) }
    /// The roll's box: the only thing over the sidebar's pane.
    var box: NSView? { window.contentView?.subviews.first { $0 !== pane } }
    func close() { window.close() }
}
