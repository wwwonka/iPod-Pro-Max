import XCTest
@testable import AppLogic

final class KeyboardNavigationTests: XCTestCase {
    private func action(_ code: UInt16, command: Bool = false, shift: Bool = false, option: Bool = false,
                        editing: Bool = false) -> KeyboardNavigation.Action? {
        KeyboardNavigation.action(keyCode: code, command: command, shift: shift, option: option, control: false, editingText: editing)
    }

    func testCommandBracketAndCommandLeftGoBack() {
        XCTAssertEqual(action(33, command: true), .back)
        XCTAssertEqual(action(123, command: true), .back)
        XCTAssertNil(action(123), "a plain left arrow stays with the list")
        XCTAssertNil(action(33, command: true, option: true))
    }

    func testTabAndShiftTabSwitchFocus() {
        XCTAssertEqual(action(48), .switchFocus)
        XCTAssertEqual(action(48, shift: true), .switchFocus)
        XCTAssertNil(action(48, command: true))
    }

    func testTextEditingKeepsEveryKey() {
        XCTAssertNil(action(48, editing: true))
        XCTAssertNil(action(123, command: true, editing: true))
    }

    func testSidebarSwallowsSpaceAndReturn() {
        XCTAssertTrue(KeyboardNavigation.sidebarSwallows(keyCode: 49))
        XCTAssertTrue(KeyboardNavigation.sidebarSwallows(keyCode: 36))
        XCTAssertFalse(KeyboardNavigation.sidebarSwallows(keyCode: 125), "arrows still move the selection")
    }
}
