import Testing
@testable import AppLogic
import iPodKit

@Suite struct AlbumSelectionRulesTests {
    let albums = ["a", "b", "c", "d", "e"]

    @Test func shiftClickAddsTheEntireRange() {
        #expect(AlbumSelectionRules.range(in: albums, from: "b", to: "d", addingTo: ["a"]) == ["a", "b", "c", "d"])
    }
    @Test func shiftClickWorksBackwards() {
        #expect(AlbumSelectionRules.range(in: albums, from: "e", to: "c", addingTo: []) == ["c", "d", "e"])
    }
    @Test func missingAnchorStartsAtTheClick() {
        #expect(AlbumSelectionRules.range(in: albums, from: "removed", to: "d", addingTo: ["a"]) == ["a", "d"])
    }
    @Test func plainMarqueeReplacesSelection() {
        #expect(AlbumSelectionRules.marquee(initial: ["a"], hits: ["b"], adding: false, toggling: false) == ["b"])
    }
    @Test func shiftMarqueeAddsToTheOriginalSelection() {
        #expect(AlbumSelectionRules.marquee(initial: ["a", "c"], hits: ["b", "c"], adding: true, toggling: false) == ["a", "b", "c"])
    }
    @Test func commandMarqueeTogglesAgainstTheOriginalSelection() {
        #expect(AlbumSelectionRules.marquee(initial: ["a", "c"], hits: ["b", "c"], adding: false, toggling: true) == ["a", "b"])
        // Moving back out of a tile restores its original state rather than toggling it again.
        #expect(AlbumSelectionRules.marquee(initial: ["a", "c"], hits: ["b"], adding: false, toggling: true) == ["a", "b", "c"])
    }
}
