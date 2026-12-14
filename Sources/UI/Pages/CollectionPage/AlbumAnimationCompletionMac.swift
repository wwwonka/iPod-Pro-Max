#if canImport(AppKitBackend)
import AppKit

/// Core Animation calls this for the actual animation end, including inherited clock speed.
/// Clear the callback on cancellation too, so a removed layer cannot retain its page.
@MainActor final class AlbumAnimationCompletion: NSObject, CAAnimationDelegate {
    private var completion: (() -> Void)?
    init(_ completion: @escaping () -> Void) { self.completion = completion }
    nonisolated func animationDidStop(_ anim: CAAnimation, finished flag: Bool) {
        MainActor.assumeIsolated {
            let completion = self.completion
            self.completion = nil
            if flag { completion?() }
        }
    }
}
#endif
