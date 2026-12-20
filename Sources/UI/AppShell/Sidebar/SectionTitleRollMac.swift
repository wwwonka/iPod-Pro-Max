#if canImport(AppKitBackend)
import AppKit
import AppLogic
import MacTheme

/// Plays `SectionTitleTransition` on the sidebar's main title after a rail click: two one-line labels
/// stacked in a fixed-height clipping box at the title's place; the old one leaves by its full height,
/// the new one enters from the other side. Nothing else moves.
@MainActor enum SectionTitleRollMac {
    /// Set by the rail click, used by the next section reload only.
    static var pending: SectionTitleTransition = .none {
        didSet {
            guard pending != .none else { return }
            // Never left for a later change (a swipe) if this click's reload didn't come.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { pending = .none }
        }
    }

    static func headerLabel(in outline: NSOutlineView) -> NSTextField? {
        guard outline.numberOfRows > 0 else { return nil }
        return (outline.view(atColumn: 0, row: 0, makeIfNecessary: false) as? Sidebar.SidebarCell)?.headerLabel
    }

    static func roll(from oldTitle: String?, in outline: NSOutlineView) {
        let transition = pending
        guard transition != .none, let oldTitle, !oldTitle.isEmpty, outline.window != nil else { return }
        outline.layoutSubtreeIfNeeded()
        // Over the list, not inside its row: rows draw their subviews flat, which would drop the motion.
        guard let label = headerLabel(in: outline), label.stringValue != oldTitle,
              let host = outline.window?.contentView else { return }
        pending = .none
        play(transition, from: oldTitle, over: label, in: host)
    }

    @discardableResult
    static func play(_ transition: SectionTitleTransition, from oldTitle: String, over label: NSTextField, in host: NSView) -> NSView {
        // As wide as the title's row, so a longer title isn't cut; as tall as one line.
        let row = label.superview.map { NSRect(x: label.frame.minX, y: label.frame.minY,
                                               width: max(label.frame.width, $0.bounds.width - label.frame.minX), height: label.frame.height) } ?? label.frame
        let box = FlippedBox(frame: host.convert(row, from: label.superview))
        box.wantsLayer = true
        box.clipsToBounds = true
        box.layer?.masksToBounds = true
        let leaving = copy(of: label, text: oldTitle), entering = copy(of: label, text: label.stringValue)
        for view in [leaving, entering] { view.frame = box.bounds; box.addSubview(view) }
        host.addSubview(box, positioned: .above, relativeTo: nil)
        label.alphaValue = 0
        let height = box.bounds.height
        let typed = SectionTitleRollStyle.self
        CATransaction.begin()
        CATransaction.setCompletionBlock {
            label.alphaValue = 1
            box.removeFromSuperview()
        }
        func fade(_ view: NSView, _ from: Float, _ to: Float) {
            let anim = CABasicAnimation(keyPath: "opacity")
            anim.fromValue = from; anim.toValue = to
            anim.duration = typed.fadeDuration
            anim.timingFunction = typed.curve
            view.layer?.opacity = to
            view.layer?.add(anim, forKey: "titleFade")
        }
        fade(leaving, 1, 0)
        fade(entering, 0, 1)
        if case .roll(let upward) = transition {
            // The box is flipped: a negative y is upward on screen.
            let out = upward ? -height : height
            func move(_ view: NSView, _ from: CGFloat, _ to: CGFloat) {
                let anim = CABasicAnimation(keyPath: "transform.translation.y")
                anim.fromValue = from; anim.toValue = to
                anim.duration = typed.moveDuration
                anim.timingFunction = typed.curve
                view.layer?.transform = CATransform3DMakeTranslation(0, to, 0)
                view.layer?.add(anim, forKey: "titleRoll")
            }
            move(leaving, 0, out)
            move(entering, -out, 0)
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

#if canImport(AppKitBackend)
extension SectionTitleRollStyle {
    static var curve: CAMediaTimingFunction {
        let p = curvePoints
        return CAMediaTimingFunction(controlPoints: p.0, p.1, p.2, p.3)
    }
}
#endif
