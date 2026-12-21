import AppKit
import AppKitBackend
@testable import AppUI
import MacTheme
import Testing

@MainActor
@Suite(.serialized) struct SectionBackButtonTests {
    private func mounted() -> (NSWindow, SectionBackButtonMac) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let back = SectionBackButtonMac()
        back.frame = NSRect(x: 10, y: 10, width: SectionControlsStyle.loupeWidth, height: SectionControlsStyle.height)
        window.contentView?.addSubview(back)
        window.orderFront(nil)
        return (window, back)
    }

    @Test func reduceMotionShowsAndHidesAtOnce() {
        let (window, back) = mounted()
        defer { window.close() }
        back.reducesMotion = { true }
        back.setShown(true)
        #expect(!back.isHidden && back.layer?.animation(forKey: "appear") == nil)
        back.setShown(false)
        #expect(back.isHidden && back.layer?.animation(forKey: "appear") == nil)
    }

    @Test func aQuickShowAfterHideEndsVisible() async throws {
        let (window, back) = mounted()
        defer { window.close() }
        back.reducesMotion = { false }
        back.setShown(true)
        #expect(!back.isHidden)
        back.setShown(false)
        #expect(!back.isHidden, "hiding animates before it hides")
        back.setShown(true)
        try await Task.sleep(for: .milliseconds(Int(SectionControlsStyle.backAppearDuration * 1000) + 200))
        #expect(!back.isHidden && back.layer?.opacity == 1, "the stale disappear never hides a chevron shown again")
        back.setShown(false)
        try await Task.sleep(for: .milliseconds(Int(SectionControlsStyle.backAppearDuration * 1000) + 200))
        #expect(back.isHidden)
    }
}
