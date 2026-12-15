import Foundation

/// Delivers a single interactive login result, including cancellation during preparation.
@MainActor
package final class WebLoginAttempt<Session: Sendable> {
    private var continuation: CheckedContinuation<Session, Error>?
    private var pendingResult: Result<Session, Error>?
    private var stop: (() -> Void)?
    package private(set) var isFinished = false

    package init() {}

    package func run(
        prepare: (() async throws -> Void)? = nil,
        start: () -> Void,
        stop: @escaping () -> Void
    ) async throws -> Session {
        if let prepare { try await prepare() }
        if let pendingResult {
            self.pendingResult = nil
            return try pendingResult.get()
        }
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            self.stop = stop
            start()
        }
    }

    package func finish(with result: Result<Session, Error>) {
        guard !isFinished else { return }
        isFinished = true
        guard let completion = continuation else {
            pendingResult = result
            return
        }
        continuation = nil
        let cleanup = stop
        stop = nil
        cleanup?()
        completion.resume(with: result)
    }
}
