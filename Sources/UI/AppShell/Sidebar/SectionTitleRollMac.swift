#if canImport(AppKitBackend)
import AppKit
import AppLogic
import MacTheme

/// Plays `SectionTitleTransition` on the sidebar's main title after a rail click: two one-line labels
/// stacked in a fixed-height clipping box at the title's place, over the real title, hidden meanwhile.
@MainActor enum SectionTitleRollMac {
    /// The roll on screen: at most one, ended before another starts.
    private struct Active { let box: NSView; let label: NSTextField }
    private static var active: Active?
    static let animationKey = "titleRoll"
    private static var pendingGeneration = 0
    /// How long a click waits for its reload.
    static let pendingTimeout = 0.5
    /// What depends on time, replaced by the tests: a delay, and the end of the transaction being built.
    static var after: (Double, @escaping @MainActor () -> Void) -> Void = { delay, work in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { work() } }
    }
    static var whenAnimationsEnd: (@escaping @MainActor () -> Void) -> Void = { work in
        CATransaction.setCompletionBlock { MainActor.assumeIsolated { work() } }
    }

    /// Set by the rail click, used by the next section reload only.
    static var pending: SectionTitleTransition = .none {
        didSet {
            pendingGeneration += 1
            guard pending != .none else { return }
            // Never left for a later change (a swipe) if this click's reload didn't come.
            let generation = pendingGeneration
            after(pendingTimeout) {
                if generation == pendingGeneration { pending = .none }
            }
        }
    }

    /// The sidebar closes, scrolls or is swiped: no roll goes on, and the last click's doesn't start.
    static func cancel() {
        pending = .none
        end()
    }

    /// Ends the roll on screen at once: the real title shows again.
    private static func end() {
        guard let ended = active else { return }
        active = nil
        ended.box.removeFromSuperview()
        ended.label.isHidden = false
    }

    static func headerLabel(in outline: NSOutlineView) -> NSTextField? {
        guard outline.numberOfRows > 0 else { return nil }
        return (outline.view(atColumn: 0, row: 0, makeIfNecessary: false) as? Sidebar.SidebarCell)?.headerLabel
    }

    /// Called after every reload of the list, which rebuilds the title's cell.
    static func roll(from oldTitle: String?, in outline: NSOutlineView) {
        // The label may be another one now: a roll still running would cover or hide the wrong title.
        end()
        let transition = pending
        guard transition != .none, let oldTitle, !oldTitle.isEmpty, outline.window != nil else { return }
        // The box lies over the window's content, not in the sidebar: closed or sliding, it would show over the page.
        guard MacChrome.shared.sidebarShown, !MacChrome.shared.isAnimatingSidebar,
              !outline.isHiddenOrHasHiddenAncestor, !outline.visibleRect.isEmpty else { return cancel() }
        outline.layoutSubtreeIfNeeded()
        // Over the list, not inside its row, where the motion doesn't show.
        guard let label = headerLabel(in: outline), label.stringValue != oldTitle,
              let host = outline.window?.contentView else { return }
        pending = .none
        play(transition, from: oldTitle, over: label, in: host)
    }

    @discardableResult
    static func play(_ transition: SectionTitleTransition, from oldTitle: String, over label: NSTextField, in host: NSView) -> NSView {
        end()
        // As wide as the title's row, so a longer title isn't cut; as tall as one line.
        let row = label.superview.map { NSRect(x: label.frame.minX, y: label.frame.minY,
                                               width: max(label.frame.width, $0.bounds.width - label.frame.minX), height: label.frame.height) } ?? label.frame
        let box = FlippedBox(frame: host.convert(row, from: label.superview))
        box.wantsLayer = true
        box.clipsToBounds = true
        box.layer?.masksToBounds = true
        let leaving = copy(of: label, text: oldTitle), entering = copy(of: label, text: label.stringValue)
        for view in [leaving, entering] { view.frame = box.bounds; box.addSubview(view) }
        // The player header must stay the window's top view: `layoutPlayerHeader` puts it back there otherwise.
        if let header = host.subviews.last(where: { $0 is PlayerHeaderMac }) {
            host.addSubview(box, positioned: .below, relativeTo: header)
        } else {
            host.addSubview(box)
        }
        // Hidden rather than transparent: the opacity follows the window's active state.
        box.alphaValue = label.alphaValue
        label.isHidden = true
        active = Active(box: box, label: label)

        typealias Style = SectionTitleRollStyle
        CATransaction.begin()
        whenAnimationsEnd {
            // A roll cut short also completes: only the one on screen may show the title again.
            // A newer click still waiting for its reload keeps its roll.
            if active?.box === box { end() }
        }
        /// One group per title, with no begin time of its own: it starts when the frame is really shown,
        /// so a page slow to build doesn't eat the beginning. The part's delay is relative to it.
        func animate(_ view: NSView, _ part: Style.Part, opacity: (from: Float, to: Float), y: (from: CGFloat, to: CGFloat)?) {
            guard let layer = view.layer else { return }
            let (x1, y1, x2, y2) = part.curve
            func child(_ keyPath: String, _ from: Any, _ to: Any, _ duration: Double) -> CABasicAnimation {
                let animation = CABasicAnimation(keyPath: keyPath)
                animation.fromValue = from; animation.toValue = to
                animation.duration = duration
                animation.beginTime = part.delay
                animation.fillMode = .both
                animation.timingFunction = CAMediaTimingFunction(controlPoints: x1, y1, x2, y2)
                return animation
            }
            let group = CAAnimationGroup()
            group.animations = [child("opacity", opacity.from, opacity.to, part.fadeDuration)]
            if let y {
                // Full size at the title's place, slightly smaller at the far end; anchored at the
                // leading edge, on the centre line.
                func pose(_ y: CGFloat) -> CATransform3D {
                    let scale = y == 0 ? 1 : CGFloat(Style.farScale)
                    let x = -layer.anchorPoint.x * layer.bounds.width, middle = (0.5 - layer.anchorPoint.y) * layer.bounds.height
                    let scaled = CATransform3DScale(CATransform3DMakeTranslation(x, middle + y, 0), scale, scale, 1)
                    return CATransform3DTranslate(scaled, -x, -middle, 0)
                }
                group.animations?.append(child("transform", pose(y.from), pose(y.to), part.moveDuration))
            }
            group.duration = part.delay + max(part.moveDuration, part.fadeDuration)
            // The last frame holds until the box goes.
            group.fillMode = .forwards
            group.isRemovedOnCompletion = false
            layer.opacity = opacity.to
            layer.add(group, forKey: animationKey)
        }
        if case .roll(let upward) = transition {
            // The box is flipped: a negative y is upward on screen.
            let distance = box.bounds.height * CGFloat(Style.travel) * (upward ? -1 : 1)
            animate(leaving, Style.leaving, opacity: (1, 0), y: (0, distance))
            animate(entering, Style.entering, opacity: (0, 1), y: (-distance, 0))
        } else {
            animate(leaving, Style.reducedFade, opacity: (1, 0), y: nil)
            animate(entering, Style.reducedFade, opacity: (0, 1), y: nil)
        }
        CATransaction.commit()
        return box
    }

    private static func copy(of label: NSTextField, text: String) -> NSTextField {
        let copy = NSTextField(labelWithString: text)
        copy.font = label.font
        copy.textColor = label.textColor
        copy.lineBreakMode = .byClipping
        copy.usesSingleLineMode = true
        copy.maximumNumberOfLines = 1
        copy.wantsLayer = true
        return copy
    }

    private final class FlippedBox: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
#endif
