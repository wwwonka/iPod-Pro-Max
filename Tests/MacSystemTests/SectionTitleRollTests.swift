import AppKit
import AppLogic
@testable import AppUI
import MacTheme
import Testing

@MainActor
@Suite(.serialized) struct SectionTitleRollTests {
    private struct Rolled { let box: NSView; let leaving: CALayer; let entering: CALayer; let label: NSTextField; let window: NSWindow }

    private func play(_ transition: SectionTitleTransition) throws -> Rolled {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.orderFront(nil)
        let host = try #require(window.contentView)
        let label = NSTextField(labelWithString: "Podcasts")
        label.font = .systemFont(ofSize: 19, weight: .bold)
        label.frame = NSRect(x: 10, y: 40, width: 200, height: 24)
        host.addSubview(label)
        let box = SectionTitleRollMac.play(transition, from: "Music", over: label, in: host)
        return Rolled(box: box, leaving: try #require(box.subviews[0].layer), entering: try #require(box.subviews[1].layer),
                      label: label, window: window)
    }

    private func move(_ layer: CALayer) -> (from: CGFloat, to: CGFloat, duration: Double)? {
        guard let anim = layer.animation(forKey: "titleRoll") as? CABasicAnimation,
              let from = anim.fromValue as? CGFloat, let to = anim.toValue as? CGFloat else { return nil }
        return (from, to, anim.duration)
    }

    @Test func bothTitlesRollUpwardInAClippedOneLineBox() throws {
        let r = try play(.roll(upward: true))
        defer { r.window.close() }
        let height = r.box.bounds.height
        #expect(r.box.clipsToBounds && r.box.layer?.masksToBounds == true && height == r.label.frame.height)
        #expect(r.label.alphaValue == 0, "the real title waits under the roll")
        // Flipped box: the old title leaves by its full height upward, the new one comes from below.
        let out = try #require(move(r.leaving)), into = try #require(move(r.entering))
        #expect(out.from == 0 && out.to == -height && into.from == height && into.to == 0)
        #expect(out.duration == SectionControlsDuration.move && into.duration == SectionControlsDuration.move)
        let fade = try #require(r.leaving.animation(forKey: "titleFade") as? CABasicAnimation)
        #expect(fade.duration == SectionTitleRollStyle.fadeDuration && r.leaving.opacity == 0 && r.entering.opacity == 1)
    }

    @Test func movingUpTheRailRollsDownward() throws {
        let r = try play(.roll(upward: false))
        defer { r.window.close() }
        let out = try #require(move(r.leaving)), into = try #require(move(r.entering))
        #expect(out.to > 0 && into.from < 0)
    }

    @Test func reduceMotionOnlyFades() throws {
        let r = try play(.fade)
        defer { r.window.close() }
        #expect(move(r.leaving) == nil && move(r.entering) == nil)
        #expect(r.leaving.animation(forKey: "titleFade") != nil && r.entering.animation(forKey: "titleFade") != nil)
    }

    @Test func theRealTitleTakesOverAtTheEnd() async throws {
        let r = try play(.roll(upward: true))
        defer { r.window.close() }
        try await Task.sleep(for: .milliseconds(Int(SectionTitleRollStyle.moveDuration * 1000) + 300))
        #expect(r.box.superview == nil && r.label.alphaValue == 1)
    }
}

private enum SectionControlsDuration { static let move = SectionTitleRollStyle.moveDuration }
