import Testing
@testable import MacTheme

@Suite struct RevealMotionTests {
    @Test func textFollowsTheCardAndLandsWithIt() {
        let row = RevealMotion.row
        #expect(row.rise == 5 && row.card.duration == 0.32)
        #expect(row.text.delay > row.card.delay)
        #expect(abs(row.text.end - row.card.end) < 0.0001)
    }
    @Test func reduceMotionOnlyFades() {
        let reduced = RevealMotion(rise: 16, duration: 0.42).respecting(reduceMotion: true)
        #expect(reduced.rise == 0 && reduced.text == reduced.card)
        #expect(reduced.card.duration == ViewTransitionTiming.reducedFade)
        #expect(RevealMotion.row.respecting(reduceMotion: false) == .row)
    }
}
