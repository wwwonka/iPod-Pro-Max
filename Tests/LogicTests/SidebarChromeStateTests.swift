import Testing
@testable import AppLogic

@Suite struct SidebarChromeStateTests {
    @Test func earlyToggleAndWidthSurviveLatePreferences() {
        var state = SidebarChromeState(defaultWidth: 203)
        let recorded = state.recordDragWidth(337.4)
        #expect(recorded == 337)
        let toggled = state.toggle()
        #expect(toggled == false)

        let restored = state.restore(open: true, width: 240)
        #expect(!restored.isOpen)
        #expect(restored.initialWidth == 337)
        #expect(restored.flushWidth == 337)
    }

    @Test func restoreAppliesSavedPreferencesWhenUserMadeNoEarlyChange() {
        var state = SidebarChromeState(defaultWidth: 203)
        let restored = state.restore(open: false, width: 325)
        #expect(!restored.isOpen)
        #expect(restored.initialWidth == 325)
        #expect(restored.flushWidth == nil)
    }

    @Test func dragCollapseAndReopenTrackWidthAndAvailability() {
        var state = SidebarChromeState(defaultWidth: 203)
        _ = state.restore(open: true, width: 250)
        let collapsed = state.collapseByDrag()
        let collapsedAgain = state.collapseByDrag()
        #expect(collapsed && !state.isOpen && !collapsedAgain)

        // Reopening mid-drag before release marks it open again.
        let reopened = state.reopenByDrag()
        #expect(reopened && state.isOpen)

        // Completing collapse saves pre-drag width for later reopen.
        let collapsedFinal = state.collapseByDrag()
        let restoredWidth = state.finishCollapsedByDrag(restoringWidth: 250.2)
        let ignoredWidth = state.finishCollapsedByDrag(restoringWidth: 80)
        #expect(collapsedFinal && restoredWidth == 250)
        #expect(state.persistedWidth == 250)
        #expect(ignoredWidth == nil)
    }

    @Test func widthClampingRespectsBounds() {
        #expect(SidebarChromeState.clampWidth(50) == SidebarChromeState.narrowest)
        #expect(SidebarChromeState.clampWidth(600) == SidebarChromeState.defaultMaxWidth)
        #expect(SidebarChromeState.clampLegacyDragWidth(900, areaWidth: 1100, panelMargin: 3) == 337)
    }
}
