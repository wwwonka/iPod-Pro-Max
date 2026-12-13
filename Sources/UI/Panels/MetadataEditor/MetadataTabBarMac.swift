#if canImport(AppKitBackend)
import AppKit
import Foundation
import iPodKit
import MediaKit

/// Section tab bar without an outer capsule background, sliding a single highlight rectangle across text tabs
/// and handling Left/Right/Down arrow navigation.
final class MetadataTabBarView: NSView {
    var onNavigate: ((Int) -> Void)?
    var onNavigateDown: (() -> Void)?
    private let highlightView = NSView()
    private weak var selectedButton: NSButton?
    private var isAnimatingPill = false

    var highlightLayer: CALayer? { highlightView.layer }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        highlightView.wantsLayer = true
        highlightView.layer?.cornerRadius = 7
        addSubview(highlightView)
        updateHighlightFill()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    func setButtons(_ buttons: [NSButton], stack: NSStackView) {
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
        ])
    }

    func selectTab(button: NSButton?, animated: Bool) {
        selectedButton = button
        guard let button else {
            highlightView.isHidden = true
            isAnimatingPill = false
            return
        }
        highlightView.isHidden = false
        layoutSubtreeIfNeeded()
        let targetFrame = convert(button.bounds, from: button)
        guard targetFrame.width > 0 else { return }
        if !animated || highlightView.frame.isEmpty {
            isAnimatingPill = false
            highlightView.frame = targetFrame
        } else {
            isAnimatingPill = true
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.28
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
                highlightView.animator().frame = targetFrame
            }, completionHandler: { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isAnimatingPill = false
                    if let currentButton = self.selectedButton, currentButton.window != nil {
                        let settledFrame = self.convert(currentButton.bounds, from: currentButton)
                        if settledFrame.width > 0 {
                            self.highlightView.frame = settledFrame
                        }
                    }
                }
            })
        }
    }

    override func layout() {
        super.layout()
        guard !isAnimatingPill else { return }
        if let button = selectedButton, button.window != nil {
            let targetFrame = convert(button.bounds, from: button)
            if targetFrame.width > 0 {
                highlightView.frame = targetFrame
            }
        }
    }

    override var acceptsFirstResponder: Bool { true }
    override func becomeFirstResponder() -> Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateHighlightFill()
    }

    private func updateHighlightFill() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        highlightView.layer?.backgroundColor = (dark
            ? NSColor.white.withAlphaComponent(0.18)
            : NSColor.black.withAlphaComponent(0.08)).cgColor
    }

    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else {
            super.keyDown(with: event)
            return
        }
        switch event.keyCode {
        case 123: // Left arrow
            onNavigate?(-1)
        case 124: // Right arrow
            onNavigate?(1)
        case 125: // Down arrow
            onNavigateDown?()
        default:
            super.keyDown(with: event)
        }
    }
}
#endif
