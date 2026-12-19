#if os(macOS)
import AppKit
import MacTheme
import Testing
@testable import AppUI

/// The rail's highlight during a sidebar swipe, in a window that is never ordered in.
@MainActor
@Suite(.serialized) struct RailSwipePlateTests {
    private let host = NSView(frame: NSRect(x: 0, y: 0, width: 60, height: 300))
    private let buttons: [RailButton]

    init() {
        host.wantsLayer = true
        buttons = (0..<3).map { index in
            let button = RailButton(title: "", target: nil, action: nil)
            button.frame = NSRect(x: 10, y: 200 - CGFloat(index) * 50, width: 36, height: 36)
            return button
        }
        buttons.forEach(host.addSubview)
        buttons[0].isCurrent = true
    }

    private func fade(_ layer: CALayer?) -> CABasicAnimation? {
        layer?.animation(forKey: RailSwipePlate.fadeKey) as? CABasicAnimation
    }

    private func end(_ plate: RailSwipePlate, _ from: Int, _ to: Int, ready: @escaping () -> Bool = { false }) {
        plate.end(in: host, from: buttons[from], landingOn: buttons[to], buttons: buttons, canHandBack: ready)
    }

    @Test func releaseFadesTheOldHighlightOutAndTheNewOneInAtOnce() throws {
        let swipe = RailSwipePlate(reduceMotion: { false })
        swipe.preview(in: host, from: buttons[0], toward: buttons[1], step: 1, progress: 1, buttons: buttons)
        let old = try #require(swipe.plate)
        #expect(old.frame.minY == 175, "never more than half way, even after a full drag")
        #expect(buttons.map(\.swipeLit) == [true, false, false])
        end(swipe, 0, 1)
        let new = try #require(swipe.plate)
        #expect(new !== old && new.frame == buttons[1].frame && swipe.leaving.count == 1 && swipe.leaving[0] === old)
        #expect(old.frame.minY == 175, "it goes from where it was seen")
        #expect(new.opacity == 1 && old.opacity == 0)
        for layer in [new, old] {
            #expect(layer.animationKeys() == [RailSwipePlate.fadeKey])
            #expect(fade(layer)?.duration == MediaRailStyle.swipeFade)
        }
        #expect(buttons.map(\.swipeLit) == [false, true, false], "the glyphs don't wait for the selection")
    }

    @Test func aNewSwipeCarriesTheHighlightStillArriving() throws {
        let swipe = RailSwipePlate(reduceMotion: { false })
        end(swipe, 0, 1)
        let arriving = try #require(swipe.plate)
        swipe.preview(in: host, from: buttons[1], toward: buttons[2], step: 1, progress: 0.2, buttons: buttons)
        #expect(swipe.plate === arriving && fade(arriving) != nil, "its fade isn't cut")
        #expect(arriving.frame.minY == 145)
        // Turned back to the first section: its highlight is still there, and lights up again.
        let first = swipe.leaving[0]
        end(swipe, 1, 0)
        #expect(swipe.plate === first && first.opacity == 1 && arriving.opacity == 0)
        #expect(swipe.leaving.count == 1 && host.layer?.sublayers?.filter { $0 === first || $0 === arriving }.count == 2)
        #expect(arriving.animationKeys()?.count == 1)
        swipe.cancel(buttons: buttons)
        #expect(first.superlayer == nil && arriving.superlayer == nil && buttons.allSatisfy { $0.swipeLit == nil })
    }

    @Test func theButtonsTakeOverOnlyOnceFadedAndSelected() async throws {
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = host
        let swipe = RailSwipePlate(reduceMotion: { false })
        var selected = false
        end(swipe, 0, 1) { selected }
        swipe.handBackIfReady(buttons: buttons) { true }
        #expect(swipe.plate != nil, "not before the fade is over")
        for _ in 0..<40 where !swipe.leaving.isEmpty { try await Task.sleep(nanoseconds: 50_000_000) }
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(swipe.leaving.isEmpty && swipe.plate != nil, "waits for the selection")
        selected = true
        swipe.handBackIfReady(buttons: buttons) { selected }
        #expect(swipe.plate == nil && buttons[1].swipeLit == nil)
    }

    @Test func reduceMotionFadesWithoutMoving() throws {
        let swipe = RailSwipePlate(reduceMotion: { true })
        swipe.preview(in: host, from: buttons[0], toward: buttons[1], step: 1, progress: 1, buttons: buttons)
        #expect(swipe.plate?.frame == buttons[0].frame)
        end(swipe, 0, 1)
        #expect(fade(swipe.plate)?.duration == ViewTransitionTiming.reducedFade)
    }

    @Test func aFadeCaughtHalfWayStaysPerceptibleAndShort() {
        #expect(MediaRailStyle.swipeFadeDuration(distance: 1) == 0.26)
        #expect(MediaRailStyle.swipeFadeDuration(distance: 0.75) < 0.26)
        #expect(MediaRailStyle.swipeFadeDuration(distance: 0.01) == 0.14)
    }

    @Test func refreshingTheDropTargetDoesNotCutTheLeavingPlate() {
        buttons[0].isCurrent = false
        #expect(buttons[0].layer?.animation(forKey: "plateFade") != nil)
        buttons[0].isDropTarget = false
        #expect(buttons[0].layer?.animation(forKey: "plateFade") != nil)
        buttons[0].isDropTarget = true
        #expect(buttons[0].layer?.animation(forKey: "plateFade") == nil)
    }
}
#endif
