#if canImport(AppKitBackend)
import AppKit
import AppLogic

/// Shares the rail's highlight between the buttons of the pages a sidebar swipe shows, until the
/// swipe has landed and the selection has caught up. `position` is the strip's, in pages.
@MainActor
final class RailSwipeHighlight {
    private var active = false
    private var landed = false
    private var generation = 0

    /// Follows the fingers: what is seen is the page's own progress, at once.
    func follow(_ position: Double, slots: [RailButton?], buttons: [RailButton]) {
        active = true
        landed = false
        generation += 1
        for (button, weight) in weights(at: position, slots: slots, buttons: buttons) { button.setSwipeWeight(weight) }
    }

    /// Follows the strip's spring through `path` (`time` from 0 to 1), on the strip's own clock.
    func settle(_ path: [(time: Double, position: Double)], duration: Double, slots: [RailButton?], buttons: [RailButton], canHandBack: @escaping () -> Bool) {
        guard let last = path.last else { return }
        follow(last.position, slots: slots, buttons: buttons)
        let expected = generation
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            // A newer swipe took the highlight over: not landed.
            guard let self, expected == self.generation else { return }
            self.landed = true
            self.handBackIfReady(buttons: buttons, canHandBack: canHandBack)
        }
        let steps = path.map { weights(at: $0.position, slots: slots, buttons: buttons) }
        for (index, button) in buttons.enumerated() {
            button.playSwipeWeights(steps.map { $0[index].1 }, at: path.map(\.time), duration: duration)
        }
        CATransaction.commit()
    }

    private func weights(at position: Double, slots: [RailButton?], buttons: [RailButton]) -> [(RailButton, Double)] {
        buttons.map { button in
            let weight = slots.indices.filter { slots[$0] === button }
                .map { SidebarSwipeSession.highlight(of: $0, at: position, count: slots.count) }.max() ?? 0
            return (button, weight)
        }
    }

    func handBackIfReady(buttons: [RailButton], canHandBack: () -> Bool) {
        guard landed, canHandBack() else { return }
        cancel(buttons: buttons)
    }

    func cancel(buttons: [RailButton]) {
        guard active else { return }
        active = false
        landed = false
        generation += 1
        buttons.forEach { $0.setSwipeWeight(nil) }
    }
}
#endif
