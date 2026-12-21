import Testing
@testable import AppLogic

@Suite struct SectionFilterSessionTests {
    let page = SectionScope.page("albums")

    @Test func draftSurvivesRefreshButResetInvalidatesDelivery() throws {
        var session = SectionFilterSession()
        _ = session.handle(.update(scope: page, text: "", revision: 0))
        _ = session.handle(.activate)
        let effects = session.handle(.changed("air", typed: true, composing: false))
        guard case let .schedule(token, delay) = effects.last else { Issue.record("missing debounce"); return }
        #expect(delay == 0.06)
        _ = session.handle(.update(scope: page, text: "", revision: 0))
        #expect(session.text == "air")
        _ = session.handle(.update(scope: page, text: "", revision: 1))
        #expect(session.text.isEmpty && !session.isOpen)
        #expect(session.handle(.elapsed(token)).isEmpty)
    }

    @Test func aRedrawSentBeforeClearingDoesNotBringTheTextBack() {
        var session = SectionFilterSession()
        _ = session.handle(.update(scope: page, text: "", revision: 0))
        _ = session.handle(.activate)
        _ = session.handle(.changed("blue", typed: false, composing: false))
        _ = session.handle(.update(scope: page, text: "blue", revision: 0))
        _ = session.handle(.clear)
        _ = session.handle(.update(scope: page, text: "blue", revision: 0))
        #expect(session.text.isEmpty && session.focused)
        // Once the page has caught up, the same text from it is a new one.
        _ = session.handle(.update(scope: page, text: "", revision: 0))
        _ = session.handle(.update(scope: page, text: "blue", revision: 0))
        #expect(session.text == "blue")
    }

    @Test func focusWhitespaceClearDismissAndScope() {
        var session = SectionFilterSession()
        _ = session.handle(.update(scope: page, text: " ", revision: 0))
        #expect(session.isOpen && !session.focused)
        _ = session.handle(.activate)
        _ = session.handle(.blurred)
        #expect(session.isOpen && !session.focused)
        let clear = session.handle(.clear)
        #expect(clear.contains(.focus) && session.isOpen && session.text.isEmpty)
        let dismiss = session.handle(.dismiss)
        #expect(dismiss.contains(.releaseFocus(restore: true)) && !session.isOpen)
        _ = session.handle(.activate)
        let scope = session.handle(.update(scope: .album("a"), text: "saved", revision: 0))
        #expect(scope == [.cancel, .releaseFocus(restore: false)])
        #expect(session.text == "saved" && session.isOpen && !session.focused)
    }

    @Test func pasteSubmitAndIME() {
        var session = SectionFilterSession()
        _ = session.handle(.update(scope: page, text: "", revision: 0))
        let paste = session.handle(.changed("Björk", typed: false, composing: false))
        #expect(paste.count == 2)
        if case let .deliver(_, text) = paste.last { #expect(text == "Björk") }
        else { Issue.record("paste must deliver") }
        #expect(session.handle(.changed("に", typed: true, composing: true)) == [.cancel])
        let commit = session.handle(.submit)
        if case let .deliver(_, text) = commit.last { #expect(text == "に") }
        else { Issue.record("commit must deliver") }
    }

    @Test func scopeAndGenerationRejectOldCallbacks() {
        var session = SectionFilterSession()
        _ = session.handle(.update(scope: page, text: "", revision: 0))
        let effects = session.handle(.changed("old", typed: true, composing: false))
        guard case let .schedule(token, _) = effects.last else { Issue.record("missing token"); return }
        _ = session.handle(.changed("new", typed: true, composing: false))
        #expect(session.handle(.elapsed(token)).isEmpty)
        _ = session.handle(.update(scope: .page("songs"), text: "", revision: 0))
        #expect(session.handle(.elapsed(token)).isEmpty)
    }

    @Test func detailResetPreservesGridRevision() {
        var filter = SectionFilter()
        let grid = SectionScope.page("albums"), album = SectionScope.album("a")
        filter.setText("grid", in: grid)
        filter.setText("album", in: album)
        let before = filter.revision(in: grid)
        filter.resetDetails()
        #expect(filter.revision(in: grid) == before)
        #expect(filter.text(in: grid) == "grid")
        #expect(filter.revision(in: album) > before)
    }
}
