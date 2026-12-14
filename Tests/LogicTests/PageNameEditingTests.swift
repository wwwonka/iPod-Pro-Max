import Testing
@testable import AppLogic

@Suite struct PageNameEditingTests {
    @Test func draftRequiresEditingAndAChangedNonemptyName() {
        var edit = PageNameEditing()
        edit.receive("iPod")
        #expect(edit.proposedName("New") == nil)
        let started = edit.setEditing(true)
        let startedAgain = edit.setEditing(true)
        #expect(started && !startedAgain)
        #expect(edit.proposedName("   ") == nil)
        #expect(edit.proposedName(" iPod ") == nil)
        #expect(edit.proposedName(" New ") == "New")
        #expect(edit.name == "iPod", "A proposal does not change the confirmed name")
    }

    @Test func cancelAndExternalRefreshKeepTheLatestConfirmedName() {
        var edit = PageNameEditing()
        edit.receive("Old")
        edit.setEditing(true)
        edit.receive("Refreshed")
        #expect(edit.isEditing && edit.name == "Refreshed")
        let stopped = edit.setEditing(false)
        let stoppedAgain = edit.setEditing(false)
        #expect(stopped && !stoppedAgain)
        #expect(edit.proposedName("Draft") == nil)
        #expect(edit.name == "Refreshed")
        edit.setEditing(true)
        let proposed = edit.proposedName("Optimistic")!
        edit.setEditing(false)
        edit.receive(proposed)
        #expect(edit.name == "Optimistic" && !edit.isEditing)
    }
}
