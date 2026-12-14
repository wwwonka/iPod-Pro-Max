import Testing
@testable import AppLogic
import iPodKit

@Suite struct PlayerHeaderRulesTests {
    final class Page {}

    @Test func searchOwnership() {
        // Kept alive: a freed page's identifier can be reused.
        let pageA = Page(), pageB = Page()
        let a = ObjectIdentifier(pageA), b = ObjectIdentifier(pageB)
        var search = PlayerHeaderRules.Search()
        #expect(!search.canFind)
        let r1 = search.claim(a)
        #expect(r1)
        let r2 = search.claim(a)
        #expect(!r2)
        let r3 = search.claim(b)
        #expect(r3)
        // Only the owner can give it up.
        let r4 = search.release(a)
        #expect(!r4)
        #expect(search.isOwner(b))
        let r5 = search.release(b)
        #expect(r5)
        #expect(!search.hasOwner)
        withExtendedLifetime((pageA, pageB)) {}
    }

    @Test func searchCollapsesInNarrowWindows() {
        var search = PlayerHeaderRules.Search()
        let r6 = search.display(windowWidth: 1200) == .hidden
        #expect(r6)
        search.claim(ObjectIdentifier(Page.self))
        let r7 = search.display(windowWidth: 1200) == .field
        #expect(r7)
        let r8 = search.display(windowWidth: 800) == .button
        #expect(r8)
        search.expand()
        let r9 = search.display(windowWidth: 800) == .field
        #expect(r9)
        let r10 = search.endEditing(text: "abba")
        #expect(!r10)
        let r11 = search.endEditing(text: "")
        #expect(r11)
        let r12 = search.display(windowWidth: 800) == .button
        #expect(r12)
        // A wide window forgets the expansion.
        search.expand()
        _ = search.display(windowWidth: 1000)
        let r13 = search.display(windowWidth: 800) == .button
        #expect(r13)
    }

    @Test func playButton() {
        typealias T = PlayerHeaderRules.Transport
        let idle = T(hasTrack: false, playing: false, hasSelection: false, optionHovered: true)
        #expect(idle.action == .none && !idle.playEnabled && idle.symbol == "play.fill")
        let selection = T(hasTrack: false, playing: false, hasSelection: true, optionHovered: false)
        #expect(selection.action == .startSelection && selection.playEnabled && !selection.skipEnabled)
        let playing = T(hasTrack: true, playing: true, hasSelection: true, optionHovered: false)
        #expect(playing.action == .toggle && playing.symbol == "pause.fill" && playing.label == "Pause")
        let stop = T(hasTrack: true, playing: true, hasSelection: false, optionHovered: true)
        #expect(stop.action == .stop && stop.symbol == "stop.fill" && stop.label == "Stop")
    }

    @Test func speakerLevels() {
        #expect([0, 0.1, 0.5, 0.9].map(PlayerHeaderRules.speakerLevel) == [0, 1, 2, 3])
    }

    @Test func launchRevealsOnce() {
        var launch = PlayerHeaderRules.Launch()
        let r14 = launch.reveal(hasWindow: true)
        #expect(!r14)
        launch.markReady()
        let r15 = launch.reveal(hasWindow: false)
        #expect(!r15)
        let r16 = launch.reveal(hasWindow: true)
        #expect(r16)
        let r17 = launch.reveal(hasWindow: true)
        #expect(!r17)
    }
}

@Suite struct PlayerHeaderSearchLifecycleTests {
    typealias Search = PlayerHeaderRules.Search
    final class Page {}

    @Test func pageTextOnlyOverridesTypingOnOwnerChangeOrReset() {
        var search = Search(); let page = Page()
        search.claim(ObjectIdentifier(page))
        #expect(search.pageText("abc", editing: false, ownerChanged: true) == "abc")
        search.delivered("abcd")
        #expect(search.pageText("abc", editing: true, ownerChanged: false) == nil, "A stale echo never rewrites what is typed")
        #expect(search.pageText("", editing: true, ownerChanged: false) == "", "The page clearing its query wins")
        #expect(search.pageText("x", editing: true, ownerChanged: true) == "x")
    }

    @Test func typingCoalescesAndReturnSubmits() {
        #expect(Search.filterDelay(text: "a", typed: true) == 0.06)
        #expect(Search.filterDelay(text: "", typed: true) == nil)
        #expect(Search.filterDelay(text: "a", typed: false) == nil)
        #expect(Search.submits(returnKey: true, typed: true, text: "a"))
        #expect(!Search.submits(returnKey: false, typed: true, text: "a"))
        #expect(Search.submits(returnKey: false, typed: false, text: "a"))
    }

    @Test func deactivationRestoresTheCaretClamped() {
        var search = Search(); let page = Page()
        search.claim(ObjectIdentifier(page))
        search.suspend(selection: .init(location: 8, length: 4))
        #expect(search.reactivate(clickedOutsideHeader: false, windowWidth: 2000, textLength: 10)
            == .focus(.init(location: 8, length: 2)))
        #expect(search.reactivate(clickedOutsideHeader: false, windowWidth: 2000, textLength: 10) == .none, "Restored once")
    }

    @Test func clickInContentOrNarrowWindowOnReactivation() {
        var search = Search(); let page = Page()
        search.claim(ObjectIdentifier(page))
        search.suspend(selection: nil)
        #expect(search.reactivate(clickedOutsideHeader: true, windowWidth: 2000, textLength: 0) == .none)
        #expect(!search.isSuspended)
        search.suspend(selection: nil)
        #expect(search.reactivate(clickedOutsideHeader: false, windowWidth: 100, textLength: 0) == .expand)
        search.suspend(selection: nil); search.forgetSuspension()
        #expect(search.reactivate(clickedOutsideHeader: false, windowWidth: 2000, textLength: 0) == .none)
    }
}
