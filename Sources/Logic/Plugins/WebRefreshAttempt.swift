import Foundation

/// Owns the result and deadline of a single on-demand web refresh.
@MainActor
package final class WebRefreshAttempt<Session: Sendable> {
    private var continuation: CheckedContinuation<Session?, Never>?
    private var timeout: Task<Void, Never>?
    private var stop: (() -> Void)?
    package private(set) var isFinished = false

    package init() {}

    package func run(
        timeoutSeconds: Double,
        start: () -> Void,
        stop: @escaping () -> Void
    ) async -> Session? {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            self.stop = stop
            timeout = Task { @MainActor [weak self] in
                do {
                    try await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
                } catch {
                    return
                }
                self?.finish(with: nil)
            }
            start()
        }
    }

    package func finish(with session: Session?) {
        guard !isFinished else { return }
        isFinished = true
        timeout?.cancel()
        timeout = nil
        let completion = continuation
        continuation = nil
        let cleanup = stop
        stop = nil
        cleanup?()
        completion?.resume(returning: session)
    }
}
