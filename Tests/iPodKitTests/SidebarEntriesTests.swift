import Testing
@testable import iPodKit

@Suite struct SidebarEntriesTests {
    @Test func defaultsHideOptionalEntries() {
        #expect(SidebarEntries.visible(hidden: nil) == ["recentMusic", "artists", "albums", "music", "favorites"])
    }
    @Test func toggleShowsAndHides() {
        let shown = SidebarEntries.toggling("classical", hidden: nil)
        #expect(SidebarEntries.isVisible("classical", hidden: shown))
        let hidden = SidebarEntries.toggling("artists", hidden: shown)
        #expect(!SidebarEntries.isVisible("artists", hidden: hidden))
    }
    @Test func lastVisibleEntryStays() {
        let all = ["a", "b"]
        let hidden = SidebarEntries.toggling("a", in: all, hidden: [])
        #expect(SidebarEntries.toggling("b", in: all, hidden: hidden) == ["a"])
    }
    @Test func hiddenSelectionFallsBackToAlbums() {
        let hidden = SidebarEntries.toggling("artists", hidden: nil)
        #expect(SidebarEntries.replacement(for: "artists", hidden: hidden) == "albums")
        #expect(SidebarEntries.replacement(for: "albums", hidden: hidden) == nil)
    }
}

@Suite struct ViewTransitionTimingTests {
    @Test func rowsStaggerThenCap() {
        #expect(ViewTransitionTiming.rowDelay(0) == ViewTransitionTiming.firstRowDelay)
        #expect(ViewTransitionTiming.rowDelay(1) > ViewTransitionTiming.rowDelay(0))
        #expect(ViewTransitionTiming.rowDelay(100) == ViewTransitionTiming.rowDelay(ViewTransitionTiming.maxStaggeredRows))
    }
}
