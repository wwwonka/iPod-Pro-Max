import Testing
@testable import AppLogic

@Suite struct WindowFrameRulesTests {
    @Test func roundingPreservesHalfPointSteps() {
        let rounded = WindowFrameRules.rounded(WindowRect(x: 10.24, y: 20.3, width: 800.7, height: 600.1))
        #expect(rounded == [10.0, 20.5, 800.5, 600.0])
    }

    @Test func restoredClampsToVisibleScreenAndRejectsTinyOrOffscreenFrames() {
        let screen = WindowRect(x: 0, y: 25, width: 1440, height: 875)
        #expect(WindowFrameRules.restored([0, 0, 100], visibleScreens: [screen]) == nil)
        #expect(WindowFrameRules.restored([0, 25, 199, 500], visibleScreens: [screen]) == nil)
        #expect(WindowFrameRules.restored([2000, 25, 800, 600], visibleScreens: [screen]) == nil)

        let clamped = WindowFrameRules.restored([1200, -20, 1600, 1000], visibleScreens: [screen])
        #expect(clamped == WindowRect(x: 0, y: 25, width: 1440, height: 875))

        let shifted = WindowFrameRules.restored([1100, 600, 500, 400], visibleScreens: [screen])
        #expect(shifted == WindowRect(x: 940, y: 500, width: 500, height: 400))
    }
}
