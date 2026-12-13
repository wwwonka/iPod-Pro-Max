#if canImport(AppKitBackend)
import AppKit
import Foundation
import iPodKit
import MediaKit

// MARK: - Helpers

@MainActor
func makeMetadataReadOnlyLabel(wraps: Bool = false) -> NSTextField {
    let label = NSTextField(labelWithString: "")
    label.font = .systemFont(ofSize: 12)
    label.textColor = .labelColor
    label.isSelectable = true
    label.isBordered = false
    label.drawsBackground = false
    if wraps {
        label.lineBreakMode = .byCharWrapping
        label.maximumNumberOfLines = 0
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    } else {
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
    }
    return label
}

/// Draws a mathematically true circular fill behind the favorite symbol.
final class CircleFavoriteButton: NSButton {
    var circleFillColor: NSColor = NSColor.white.withAlphaComponent(0.08) {
        didSet { needsDisplay = true }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override func draw(_ dirtyRect: NSRect) {
        let side = min(bounds.width, bounds.height)
        if side > 0 {
            let circleRect = NSRect(
                x: (bounds.width - side) * 0.5,
                y: (bounds.height - side) * 0.5,
                width: side,
                height: side
            )
            circleFillColor.setFill()
            NSBezierPath(ovalIn: circleRect).fill()
        }
        super.draw(dirtyRect)
    }
}

final class HoverActionButton: NSButton {
    var hoverText = ""
    var onHoverChanged: ((Bool) -> Void)?
    var onRightClick: ((NSEvent) -> Void)?
    private(set) var isHovered = false
    private let glyphView = NSImageView()
    private var trackingArea: NSTrackingArea?
    private var transitionGeneration = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        glyphView.translatesAutoresizingMaskIntoConstraints = false
        glyphView.imageAlignment = .alignCenter
        glyphView.imageScaling = .scaleProportionallyDown
        addSubview(glyphView)
        NSLayoutConstraint.activate([
            glyphView.centerXAnchor.constraint(equalTo: centerXAnchor),
            glyphView.centerYAnchor.constraint(equalTo: centerYAnchor),
            glyphView.widthAnchor.constraint(equalTo: widthAnchor),
            glyphView.heightAnchor.constraint(equalTo: heightAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    var symbolImage: NSImage? {
        didSet { glyphView.image = symbolImage }
    }

    var glyphTintColor: NSColor? = .secondaryLabelColor {
        didSet { glyphView.contentTintColor = glyphTintColor }
    }

    override var isEnabled: Bool {
        didSet { glyphView.alphaValue = isEnabled ? 1.0 : 0.45 }
    }

    func playAppear() {
        transitionGeneration += 1
        let gen = transitionGeneration
        alphaValue = 1
        glyphView.alphaValue = isEnabled ? 1.0 : 0.45
        if #available(macOS 14, *) {
            glyphView.removeAllSymbolEffects()
            glyphView.addSymbolEffect(.disappear, options: .default, animated: false)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.transitionGeneration == gen else { return }
                self.glyphView.addSymbolEffect(.appear)
            }
        } else {
            alphaValue = 0
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.25
                animator().alphaValue = 1
            }
        }
    }

    func playDisappear(completion: @escaping () -> Void) {
        transitionGeneration += 1
        let gen = transitionGeneration
        if #available(macOS 14, *) {
            glyphView.removeAllSymbolEffects()
            glyphView.addSymbolEffect(.disappear)
        } else {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.24
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
                animator().alphaValue = 0
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) { [weak self] in
            guard let self, self.transitionGeneration == gen else { return }
            completion()
        }
    }

    func cancelVisibilityTransition() {
        transitionGeneration += 1
        alphaValue = 1
        if #available(macOS 14, *) {
            glyphView.removeAllSymbolEffects()
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden else { return nil }
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        onHoverChanged?(false)
    }

    override func rightMouseDown(with event: NSEvent) {
        if let onRightClick {
            onRightClick(event)
        } else {
            super.rightMouseDown(with: event)
        }
    }
}

/// Action button wrapper that calmly reveals a contextual hint label beside the icon after a brief hover dwell.
final class SlidingHintActionControl: NSView {
    let button = HoverActionButton()
    var onDefaultTint: (() -> NSColor)?
    var isDisappearing = false

    private let hintClipView = NSView()
    private let hintLabel = NSTextField(labelWithString: "")
    private var hintWidthConstraint: NSLayoutConstraint!
    private var isHovered = false
    private var isHintExpanded = false
    private var hoverDwellWorkItem: DispatchWorkItem?
    private var currentHintText: String

    init(hoverText: String) {
        self.currentHintText = hoverText
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        button.hoverText = hoverText
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)

        hintClipView.translatesAutoresizingMaskIntoConstraints = false
        hintClipView.wantsLayer = true
        hintClipView.layer?.masksToBounds = true
        hintClipView.alphaValue = 0

        hintLabel.stringValue = hoverText
        hintLabel.font = .systemFont(ofSize: 11, weight: .medium)
        hintLabel.textColor = .secondaryLabelColor
        hintLabel.lineBreakMode = .byClipping
        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        hintLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        hintClipView.addSubview(hintLabel)

        addSubview(button)
        addSubview(hintClipView)

        hintWidthConstraint = hintClipView.widthAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            button.leadingAnchor.constraint(equalTo: leadingAnchor),
            button.topAnchor.constraint(equalTo: topAnchor),
            button.bottomAnchor.constraint(equalTo: bottomAnchor),

            hintClipView.leadingAnchor.constraint(equalTo: button.trailingAnchor),
            hintClipView.trailingAnchor.constraint(equalTo: trailingAnchor),
            hintClipView.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            hintClipView.heightAnchor.constraint(equalTo: button.heightAnchor),
            hintWidthConstraint,

            hintLabel.leadingAnchor.constraint(equalTo: hintClipView.leadingAnchor, constant: 4),
            hintLabel.centerYAnchor.constraint(equalTo: hintClipView.centerYAnchor),
        ])

        button.onHoverChanged = { [weak self] hovering in
            self?.setHovered(hovering)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    func setHoverText(_ text: String) {
        currentHintText = text
        button.hoverText = text
        hintLabel.stringValue = text
        if isHintExpanded {
            animateHintWidth(to: targetExpandedWidth(), duration: 0.24)
        }
    }

    func collapseHintImmediately() {
        hoverDwellWorkItem?.cancel()
        hoverDwellWorkItem = nil
        isHovered = false
        isHintExpanded = false
        button.glyphTintColor = onDefaultTint?() ?? .secondaryLabelColor
        hintWidthConstraint.constant = 0
        hintClipView.alphaValue = 0
    }

    private func targetExpandedWidth() -> CGFloat {
        guard !currentHintText.isEmpty else { return 0 }
        return ceil(hintLabel.intrinsicContentSize.width) + 10
    }

    private func setHovered(_ hovering: Bool) {
        hoverDwellWorkItem?.cancel()
        hoverDwellWorkItem = nil
        isHovered = hovering
        button.glyphTintColor = hovering ? .labelColor : (onDefaultTint?() ?? .secondaryLabelColor)

        if hovering {
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.isHovered else { return }
                self.isHintExpanded = true
                self.animateHintWidth(to: self.targetExpandedWidth(), alpha: 1, duration: 0.28)
            }
            hoverDwellWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.26, execute: work)
        } else {
            isHintExpanded = false
            animateHintWidth(to: 0, alpha: 0, duration: 0.20)
        }
    }

    private func animateHintWidth(to width: CGFloat, alpha: CGFloat? = nil, duration: CFTimeInterval = 0.28) {
        hintWidthConstraint.constant = width
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = duration
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
            ctx.allowsImplicitAnimation = true
            self.superview?.layoutSubtreeIfNeeded()
            if let alpha {
                self.hintClipView.animator().alphaValue = alpha
            }
        }
    }
}

/// Multi-line comments container backed by a real non-interactive `NSTextField` bezel so its fill,
/// vibrancy, corner radius, and border match every single-line text field in the Details tab pixel-for-pixel.
final class MetadataCommentsBoxView: NSView {
    private final class BackdropTextField: NSTextField {
        override var acceptsFirstResponder: Bool { false }
        override var canBecomeKeyView: Bool { false }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    private let backdropField = BackdropTextField()
    var onLayoutChanged: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        backdropField.isEditable = true
        backdropField.isSelectable = false
        backdropField.isBezeled = true
        backdropField.bezelStyle = .squareBezel
        backdropField.drawsBackground = true
        backdropField.focusRingType = .none
        backdropField.refusesFirstResponder = true
        backdropField.stringValue = ""
        backdropField.translatesAutoresizingMaskIntoConstraints = false
        addSubview(backdropField)

        NSLayoutConstraint.activate([
            backdropField.topAnchor.constraint(equalTo: topAnchor),
            backdropField.bottomAnchor.constraint(equalTo: bottomAnchor),
            backdropField.leadingAnchor.constraint(equalTo: leadingAnchor),
            backdropField.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override func layout() {
        super.layout()
        onLayoutChanged?()
    }

    func embed(_ scrollView: NSScrollView) {
        scrollView.drawsBackground = false
        scrollView.contentView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
        ])
    }
}

final class DigitsOnlyFormatter: Formatter {
    override func string(for obj: Any?) -> String? {
        obj as? String
    }

    override func getObjectValue(_ obj: AutoreleasingUnsafeMutablePointer<AnyObject?>?, for string: String, errorDescription error: AutoreleasingUnsafeMutablePointer<NSString?>?) -> Bool {
        obj?.pointee = string as NSString
        return true
    }

    override func isPartialStringValid(_ partialString: String, newEditingString newString: AutoreleasingUnsafeMutablePointer<NSString?>?, errorDescription error: AutoreleasingUnsafeMutablePointer<NSString?>?) -> Bool {
        partialString.allSatisfy(\.isASCII) && partialString.allSatisfy { $0.isNumber }
    }
}
#endif
