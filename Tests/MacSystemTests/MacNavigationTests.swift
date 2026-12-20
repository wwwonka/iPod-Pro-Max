#if os(macOS)
import AppKit
import AppLogic
import Testing
@testable import AppUI

@MainActor
@Suite struct MacNavigationTests {
    private func key(_ code: UInt16, characters: String = "") throws -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: code
        ))
    }

    @Test func sidebarRailAndContentArrowCodesStayDistinct() throws {
        #expect(PageFocusMemory.keyCode(try key(123), is: 123))
        #expect(PageFocusMemory.keyCode(try key(124), is: 124))
        #expect(!PageFocusMemory.keyCode(try key(126), is: 123))
    }

    @Test func railStepUsesTheExistingSectionOrder() {
        var model = MediaRailModel(
            railItems: [.music, .podcasts, .videos],
            hiddenItems: [],
            swipesToDevice: false
        )
        model.beginSelection(.podcasts)
        #expect(model.section(steppedBy: -1) == .music)
        #expect(model.section(steppedBy: 1) == .videos)
        #expect(model.section(steppedBy: -3) == nil)
    }

    @Test func contentLeftLeavesTextFieldsAlone() throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let field = NSTextField(string: "Keep the caret")
        window.contentView?.addSubview(field)
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(field)
        let outline = MusicDropOutlineView(frame: NSRect(x: 0, y: 0, width: 160, height: 240))
        window.contentView?.addSubview(outline)

        PageFocusMemory.leaveContentLeft(try key(123), in: window, atLeftEdge: true)
        #expect(!(window.firstResponder is MusicDropOutlineView))
    }

    @Test func railMoveCanGiveRightArrowBackToSidebar() throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        let rail = MediaRailView(model: MediaRailModel(
            railItems: [.music, .podcasts, .videos],
            hiddenItems: [],
            swipesToDevice: false
        ))
        rail.frame = NSRect(x: 0, y: 0, width: 68, height: 240)
        window.contentView?.addSubview(rail)
        let outline = MusicDropOutlineView(frame: NSRect(x: 68, y: 0, width: 252, height: 240))
        window.contentView?.addSubview(outline)
        rail.focusCurrentSection()

        rail.keyDown(with: try key(125))
        rail.keyDown(with: try key(124))
        #expect(PageFocusMemory.sidebar(in: window) === outline)
    }
}
#endif
