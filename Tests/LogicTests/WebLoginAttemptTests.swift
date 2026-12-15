import AppLogic
import XCTest

final class WebLoginAttemptTests: XCTestCase {
    @MainActor
    func testCancellationDuringPreparationDoesNotStartTheView() async {
        let attempt = WebLoginAttempt<String>()
        do {
            _ = try await attempt.run(
                prepare: {
                    await Task.yield()
                    attempt.finish(with: .failure(CancellationError()))
                },
                start: { XCTFail("Cancelled before the view started") },
                stop: { XCTFail("No view to stop") }
            )
            XCTFail("Expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }

    @MainActor
    func testClosingTheViewCompletesTheAttemptOnce() async throws {
        let attempt = WebLoginAttempt<String>()
        var stops = 0
        let value = try await attempt.run(start: {
            attempt.finish(with: .success("fixture"))
            attempt.finish(with: .failure(CancellationError()))
        }, stop: {
            stops += 1
        })
        XCTAssertEqual(value, "fixture")
        XCTAssertEqual(stops, 1)
    }
}
