import XCTest
@testable import AppLogic

final class SectionTitleTransitionTests: XCTestCase {
    func testARailClickRollsInTheRailsDirection() {
        XCTAssertEqual(SectionTitleTransition.choose(byRailClick: true, from: 0, to: 2, reduceMotion: false), .roll(upward: true))
        XCTAssertEqual(SectionTitleTransition.choose(byRailClick: true, from: 2, to: 0, reduceMotion: false), .roll(upward: false))
    }
    func testOnlyARailClickRolls() {
        XCTAssertEqual(SectionTitleTransition.choose(byRailClick: false, from: 0, to: 1, reduceMotion: false), .none)
    }
    func testReduceMotionOnlyFades() {
        XCTAssertEqual(SectionTitleTransition.choose(byRailClick: true, from: 0, to: 1, reduceMotion: true), .fade)
    }
    func testTheSameSectionChangesNothing() {
        XCTAssertEqual(SectionTitleTransition.choose(byRailClick: true, from: 1, to: 1, reduceMotion: false), .none)
    }
}
