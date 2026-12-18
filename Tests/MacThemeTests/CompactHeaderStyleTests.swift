import CoreGraphics
import Testing
@testable import MacTheme

@Suite struct CompactHeaderStyleTests {
    @Test func counterAndOpenFieldFitBeforeButtons() {
        for width: CGFloat in [500, 760, 1200] {
            for preferred: CGFloat in [70, 190, 290] {
                let controls = CompactHeaderStyle.controlsFrame(width: width, buttonCount: 3, preferred: preferred)
                let text = CompactHeaderStyle.textFrames(width: width, buttonCount: 3, controlsWidth: preferred)
                #expect(controls.midY == 28)
                #expect(text.title.maxX <= controls.minX && text.subtitle.maxX <= controls.minX)
                for button in CompactHeaderStyle.buttonFrames(width: width, count: 3) {
                    #expect(controls.maxX <= button.minX)
                }
            }
        }
    }

    private func visible(_ offset: CGFloat, was: Bool, threshold: CGFloat = 300, maxOffset: CGFloat = 1000) -> Bool {
        CompactHeaderStyle.isVisible(offset: offset, threshold: threshold, maxOffset: maxOffset, wasVisible: was)
    }

    @Test func showsOnceTheButtonsAreGone() {
        #expect(!visible(0, was: false))
        #expect(!visible(299.5, was: false))
        #expect(visible(300, was: false))
    }

    @Test func hysteresisKeepsItSteadyAtTheEdge() {
        let back = 300 - CompactHeaderStyle.hysteresis
        #expect(visible(299, was: true))
        #expect(visible(back, was: true))
        #expect(!visible(back - 0.5, was: true))
        #expect(!visible(299, was: false))
    }

    @Test func aShortPageNeverShowsIt() {
        // Bouncing past the end of a page that can't scroll that far changes nothing.
        #expect(!visible(400, was: false, maxOffset: 0))
        #expect(!visible(400, was: true, maxOffset: 299))
        #expect(!visible(400, was: false, threshold: 0))
    }

    @Test func pinnedColumnsDecideAnEarlierThreshold() {
        #expect(CompactHeaderStyle.threshold(buttonsBottom: 306, columnsTop: nil) == 306)
        #expect(CompactHeaderStyle.threshold(buttonsBottom: 306, columnsTop: 326) == 326 - CompactHeaderStyle.height)
        #expect(CompactHeaderStyle.threshold(buttonsBottom: 200, columnsTop: 326) == 200)
    }

    @Test func aRevealedRowClearsTheHeader() {
        #expect(CompactHeaderStyle.offsetRevealing(rowTop: 1000, offset: 980, covered: 86) == 914)
        #expect(CompactHeaderStyle.offsetRevealing(rowTop: 1000, offset: 900, covered: 86) == nil)
        #expect(CompactHeaderStyle.offsetRevealing(rowTop: 40, offset: 30, covered: 56) == 0)
    }

    @Test func buttonsEndOnTheMarginAndTextStopsBeforeThem() {
        let frames = CompactHeaderStyle.buttonFrames(width: 800, count: 3)
        #expect(frames.count == 3)
        #expect(frames[0].maxX == 800 - CompactHeaderStyle.margin)
        #expect(frames[1].maxX < frames[0].minX && frames[2].maxX < frames[1].minX)
        let text = CompactHeaderStyle.textFrames(width: 800, buttonCount: 3)
        #expect(text.title.maxX < frames[2].minX)
        #expect(text.title.maxY == text.subtitle.minY)
        #expect(text.subtitle.maxY <= CompactHeaderStyle.height)
        #expect(CompactHeaderStyle.textFrames(width: 40, buttonCount: 3).title.width == 0)
    }
}
