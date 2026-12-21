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

    /// Lets the animations end, and their completion run.
    private func settle() async throws {
        try await Task.sleep(for: .seconds(Style.entering.delay + Style.entering.moveDuration + 0.3))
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

    @Test func aQuickSecondClickReplacesTheRoll() async throws {
        let (window, host, first) = try stage()
        defer { window.close() }
        let firstBox = SectionTitleRollMac.play(.roll(upward: true), from: "Music", over: first, in: host)
        // The same label again, as when the list reuses the title's cell.
        let secondBox = SectionTitleRollMac.play(.roll(upward: true), from: "Podcasts", over: first, in: host)
        #expect(firstBox.superview == nil && secondBox.superview === host, "one box at a time")
        // The first roll's completion, called once its layers are gone, must leave the second alone.
        CATransaction.flush()
        try await Task.sleep(for: .milliseconds(20))
        #expect(first.isHidden == (secondBox.superview != nil), "the title never shows under a running roll")
        // Another label: the first one must not stay hidden.
        let other = title("Videos", in: host)
        let thirdBox = SectionTitleRollMac.play(.roll(upward: false), from: "Audiobooks", over: other, in: host)
        #expect(secondBox.superview == nil && !first.isHidden && other.isHidden)
        try await settle()
        #expect(thirdBox.superview == nil && !other.isHidden)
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

    @Test func theTitleKeepsTheOpacityOfAnInactiveWindow() async throws {
        let (window, host, label) = try stage()
        defer { window.close() }
        label.alphaValue = 0.45
        let box = SectionTitleRollMac.play(.roll(upward: true), from: "Music", over: label, in: host)
        #expect(abs(box.alphaValue - 0.45) < 0.001)
        try await settle()
        #expect(!label.isHidden && abs(label.alphaValue - 0.45) < 0.001)
    }

    @Test func anEarlierClicksTimeoutSparesTheNextClick() async throws {
        SectionTitleRollMac.pending = .roll(upward: true)
        try await Task.sleep(for: .milliseconds(300))
        SectionTitleRollMac.pending = .roll(upward: false)
        try await Task.sleep(for: .milliseconds(280))
        #expect(SectionTitleRollMac.pending == .roll(upward: false))
        SectionTitleRollMac.pending = .none
    }
}
