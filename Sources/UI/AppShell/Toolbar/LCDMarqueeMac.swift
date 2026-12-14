#if canImport(AppKitBackend)
import AppKit
import SwiftCrossUI

/// Two copies form a seamless leftward loop, with a short rest at the start.
/// Core Animation owns the loop; pause, occlusion and reduced motion remove it.
@MainActor final class LCDMarquee: NSView {
    let label = NSTextField(labelWithString: "")
    private let continuation = NSTextField(labelWithString: "")
    var onClick: () -> Void = {}
    var tracksClick = false
    var stringValue: String { get { label.stringValue } set { setText(newValue) } }
    var canAnimate = false {
        didSet { guard canAnimate != oldValue else { return }; if !canAnimate { stop() }; needsLayout = true }
    }
    var isPaused = false {
        didSet {
            guard isPaused != oldValue else { return }
            if isPaused { freezeMarquee() } else { resumeMarquee() }
        }
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        tracksClick && !stringValue.isEmpty ? super.hitTest(point) : nil
    }
    override func mouseDown(with event: NSEvent) {
        guard tracksClick, let window else {
            superview?.mouseDown(with: event)
            return
        }
        let downPoint = event.locationInWindow
        var dragged = false
        var releasedInside = false
        window.trackEvents(matching: [.leftMouseDragged, .leftMouseUp], timeout: .greatestFiniteMagnitude, mode: .eventTracking) { [weak self] ev, stop in
            guard let self, let ev else { stop.pointee = true; return }
            if ev.type == .leftMouseDragged {
                let p = ev.locationInWindow
                if hypot(p.x - downPoint.x, p.y - downPoint.y) >= 3 {
                    dragged = true
                    stop.pointee = true
                }
            } else {
                releasedInside = self.bounds.contains(self.convert(ev.locationInWindow, from: nil))
                stop.pointee = true
            }
        }
        if dragged {
            window.performDrag(with: event)
        } else if releasedInside {
            onClick()
        }
    }
    override init(frame: NSRect) {
        super.init(frame: frame); wantsLayer = true; layer?.masksToBounds = true
        for view in [label, continuation] {
            view.font = .systemFont(ofSize: 12, weight: .medium)
            view.lineBreakMode = .byClipping; view.wantsLayer = true; addSubview(view)
        }
        continuation.setAccessibilityHidden(true)
    }
    convenience init(fontSize: CGFloat, weight: NSFont.Weight, color: NSColor) {
        self.init(frame: .zero)
        for view in [label, continuation] { view.font = .systemFont(ofSize: fontSize, weight: weight); view.textColor = color }
    }
    required init?(coder: NSCoder) { fatalError() }
    var naturalWidth: CGFloat { label.intrinsicContentSize.width }
    /// Where the text's baseline is, from the bottom of this view, and its font's x-height.
    var baselineFromBottom: CGFloat { bounds.height - label.firstBaselineOffsetFromTop }
    var xHeight: CGFloat { label.font?.xHeight ?? 6 }
    func setText(_ text: String) {
        guard label.stringValue != text else { return }
        stop(); label.stringValue = text; continuation.stringValue = text; needsLayout = true
    }
    override func layout() {
        super.layout()
        let overflowing = naturalWidth > bounds.width + 4
        let width = max(bounds.width, naturalWidth)
        let oldFrame = label.frame
        label.alignment = overflowing ? .left : .center
        continuation.alignment = .left
        label.frame = NSRect(x: 0, y: 0, width: width, height: bounds.height)
        continuation.frame = NSRect(x: width + 32, y: 0, width: width, height: bounds.height)
        continuation.isHidden = !overflowing
        if oldFrame != label.frame { stop() }
        scrollOnce()
    }
    #if APP_CHECKS
    func checkLoop() {
        layoutSubtreeIfNeeded()
        guard naturalWidth > bounds.width + 4, canAnimate, window?.occlusionState.contains(.visible) == true, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        precondition(label.layer?.animation(forKey: "marquee")?.repeatCount == .infinity)
        precondition(continuation.layer?.animation(forKey: "marquee") != nil)
        canAnimate = false
        precondition(label.layer?.animation(forKey: "marquee") == nil && continuation.layer?.animation(forKey: "marquee") == nil)
        canAnimate = true; layoutSubtreeIfNeeded()
        precondition(label.layer?.animation(forKey: "marquee") != nil, "Resuming a visible long label restores its loop")
    }
    #endif
    func stop() {
        for view in [label, continuation] {
            if let layer = view.layer {
                layer.speed = 1
                layer.timeOffset = 0
                layer.beginTime = 0
                layer.removeAnimation(forKey: "marquee")
            }
        }
    }
    private func freezeMarquee() {
        for view in [label, continuation] {
            guard let layer = view.layer, layer.animation(forKey: "marquee") != nil, layer.speed != 0 else { continue }
            let pausedTime = layer.convertTime(CACurrentMediaTime(), from: nil)
            layer.speed = 0
            layer.timeOffset = pausedTime
        }
    }
    private func resumeMarquee() {
        for view in [label, continuation] {
            guard let layer = view.layer, layer.speed == 0 else { continue }
            let pausedTime = layer.timeOffset
            layer.speed = 1
            layer.timeOffset = 0
            layer.beginTime = 0
            let timeSincePause = layer.convertTime(CACurrentMediaTime(), from: nil) - pausedTime
            layer.beginTime = timeSincePause
        }
    }
    func scrollOnce() {
        guard canAnimate, !isHidden, window?.occlusionState.contains(.visible) == true, bounds.width > 0, naturalWidth > bounds.width + 4,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              label.layer?.animation(forKey: "marquee") == nil else { return }
        let distance = naturalWidth + 32
        let travel = Double(distance) / 20, rest = 2.4
        let animation = CAKeyframeAnimation(keyPath: "transform.translation.x")
        animation.values = [0, 0, -distance]
        animation.keyTimes = [0, NSNumber(value: rest / (rest + travel)), 1]
        animation.duration = rest + travel; animation.repeatCount = .infinity
        animation.calculationMode = .linear
        for view in [label, continuation] {
            if let layer = view.layer {
                layer.speed = 1
                layer.timeOffset = 0
                layer.beginTime = 0
                layer.add(animation, forKey: "marquee")
            }
        }
        if isPaused { freezeMarquee() }
    }
}
#endif
