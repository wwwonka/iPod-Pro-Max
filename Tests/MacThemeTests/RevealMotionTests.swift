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
    @Test func lessTimeMakesItQuickerSmallerAndEasierToRead() {
        #expect(RevealMotion.row.lasting(1) == .row && RevealMotion.row.startOpacity == 0)
        var previous = RevealMotion.row
        for duration in [0.2, 0.1, RevealMotion.shortest] {
            let motion = RevealMotion.row.lasting(duration)
            #expect(abs(motion.card.duration - duration) < 0.0001 && abs(motion.text.end - motion.card.end) < 0.0001)
            #expect(motion.rise < previous.rise && motion.startOpacity > previous.startOpacity && motion.startOpacity < 1)
            previous = motion
        }
        #expect(previous.startOpacity > 0.5)
        let reduced = RevealMotion.row.respecting(reduceMotion: true).lasting(0.1)
        #expect(reduced.rise == 0 && reduced.card.duration == 0.1)
    }
}
