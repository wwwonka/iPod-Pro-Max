#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import iPodKit
import SwiftCrossUI

final class HoverSymbolButton: NSButton {
    private let outline: String
    private let filled: String
    private var tracking: NSTrackingArea?
    private(set) var hovered = false
    private var waitsForMovement = false
    private let glyphView = NSImageView()

    init(outline: String, filled: String) {
        self.outline = outline; self.filled = filled
        super.init(frame: .zero)
        isBordered = false; imagePosition = .imageOnly; focusRingType = .none
        glyphView.wantsLayer = true
        addSubview(glyphView)
        refresh(animated: false)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() { super.layout(); glyphView.frame = bounds }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
    override func cursorUpdate(with event: NSEvent) { NSCursor.arrow.set() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); window?.acceptsMouseMovedEvents = true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isEnabled, alphaValue > 0.01, super.hitTest(point) != nil else { return nil }
        return self
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let next = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeInActiveApp], owner: self)
        addTrackingArea(next); tracking = next
    }
    override func mouseEntered(with event: NSEvent) {
        guard !waitsForMovement, isEnabled else { return }
        setHovered(true)
    }
    override func mouseMoved(with event: NSEvent) {
        guard isEnabled else { return }
        waitsForMovement = false
        setHovered(true)
    }
    override func mouseExited(with event: NSEvent) { setHovered(false) }
    private func setHovered(_ value: Bool) {
        guard hovered != value else { return }
        hovered = value
        refresh(animated: true)
    }
    func prepareForAppearance() {
        waitsForMovement = true
        hovered = false
        refresh(animated: false)
    }
    func playAppear() { fade(to: 1, completion: {}) }
    func playDisappear(completion: @escaping () -> Void) { fade(to: 0, completion: completion) }
    private func fade(to alpha: CGFloat, completion: @escaping () -> Void) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : alpha > 0 ? SymbolInteraction.hoverFadeIn : SymbolInteraction.hoverFadeOut
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            animator().alphaValue = alpha
        }, completionHandler: completion)
    }
    private func refresh(animated: Bool) {
        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let fade = CATransition(); fade.type = .fade
            fade.duration = hovered ? SymbolInteraction.hoverFadeIn : SymbolInteraction.hoverFadeOut
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            glyphView.layer?.add(fade, forKey: "symbolHover")
        } else { glyphView.layer?.removeAnimation(forKey: "symbolHover") }
        if #available(macOS 11.0, *) {
            glyphView.image = NSImage(systemSymbolName: hovered ? filled : outline, accessibilityDescription: nil)
            glyphView.symbolConfiguration = .init(pointSize: 15, weight: .regular)
        }
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        glyphView.contentTintColor = hovered ? (dark ? .white : .black) : .secondaryLabelColor
    }
}
#endif
