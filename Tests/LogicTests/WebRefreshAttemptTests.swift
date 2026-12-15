import AppLogic
import XCTest

final class WebRefreshAttemptTests: XCTestCase {
    @MainActor
    func testRefreshTearsDownOnceBeforeDeliveringResult() async {
        let attempt = WebRefreshAttempt<String>()
        var events: [String] = []
        let value = await attempt.run(timeoutSeconds: 15, start: {
            events.append("start")
            attempt.finish(with: "fixture")
            attempt.finish(with: nil)
        }, stop: {
            events.append("stop")
        })
        XCTAssertEqual(value, "fixture")
        XCTAssertEqual(events, ["start", "stop"])
        XCTAssertTrue(attempt.isFinished)
    }

    @MainActor
    func testRefreshDeadlineTearsDownAnUnresponsiveView() async {
        let attempt = WebRefreshAttempt<String>()
        var stopped = false
        let value = await attempt.run(timeoutSeconds: 0, start: {}, stop: { stopped = true })
        XCTAssertNil(value)
        XCTAssertTrue(stopped)
    }
}
