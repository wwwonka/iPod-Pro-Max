import AppKit
import AppLogic
@testable import AppUI
import MacTheme
import Testing

@MainActor
@Suite(.serialized) struct SectionTitleRollTests {
    private func sample(_ transition: SectionTitleTransition) async throws -> (box: NSView, out: [CGFloat], in: [CGFloat], outAlpha: [Float], inAlpha: [Float]) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.orderFront(nil)
        let host = window.contentView!
        let label = NSTextField(labelWithString: "Podcasts")
        label.font = .systemFont(ofSize: 19, weight: .bold)
        label.frame = NSRect(x: 10, y: 40, width: 200, height: 24)
        host.addSubview(label)
        let box = SectionTitleRollMac.play(transition, from: "Music", over: label, in: host)
        #expect(box.layer?.masksToBounds == true && box.clipsToBounds && box.frame.height == label.frame.height && label.alphaValue == 0)
        let (leaving, entering) = (box.subviews[0], box.subviews[1])
        var out: [CGFloat] = [], into: [CGFloat] = [], outAlpha: [Float] = [], inAlpha: [Float] = []
        for _ in 0..<4 {
            try await Task.sleep(for: .milliseconds(50))
            out.append(leaving.layer?.presentation()?.transform.m42 ?? .nan)
            into.append(entering.layer?.presentation()?.transform.m42 ?? .nan)
            outAlpha.append(leaving.layer?.presentation()?.opacity ?? .nan)
            inAlpha.append(entering.layer?.presentation()?.opacity ?? .nan)
        }
        try await Task.sleep(for: .milliseconds(Int(SectionTitleRollStyle.moveDuration * 1000) + 150))
        #expect(box.superview == nil && label.alphaValue == 1, "the real title takes over at the end")
        return (box, out, into, outAlpha, inAlpha)
    }

    @Test func bothTitlesRollUpwardMidAnimation() async throws {
        let s = try await sample(.roll(upward: true))
        // Flipped box: the leaving title goes to negative y (up), the entering one comes from positive y (below).
        #expect(s.out.first! < -1 && s.out.last! < s.out.first! + 0.5)
        #expect(s.in.first! > 1 && s.in.last! < s.in.first!)
        #expect(s.outAlpha.first! < 1 && s.inAlpha.first! > 0)
    }

    @Test func movingUpTheRailRollsDownward() async throws {
        let s = try await sample(.roll(upward: false))
        #expect(s.out.first! > 1 && s.in.first! < -1)
    }

    @Test func reduceMotionOnlyFades() async throws {
        let s = try await sample(.fade)
        #expect(s.out.allSatisfy { abs($0) < 0.01 } && s.in.allSatisfy { abs($0) < 0.01 })
        #expect(s.outAlpha.first! < 1 && s.inAlpha.first! > 0)
    }
}
