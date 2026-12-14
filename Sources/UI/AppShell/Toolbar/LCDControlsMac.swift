#if canImport(AppKitBackend)
import AppKit

@MainActor final class LCDModeButton: ToolbarPlaybackButton {
    override func hitTest(_ point: NSPoint) -> NSView? { alphaValue < 0.99 || !isEnabled ? nil : super.hitTest(point) }
    var makeMenu: () -> NSMenu = { NSMenu() }
    override func rightMouseDown(with event: NSEvent) { guard isEnabled else { return }; NSMenu.popUpContextMenu(makeMenu(), with: event, for: self) }
}

@MainActor final class LCDHoverLabel: NSView {
    var font: NSFont? { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    var alignment: NSTextAlignment = .center { didSet { needsDisplay = true } }
    var drawsBackground = true { didSet { needsDisplay = true } }
    var backgroundColor: NSColor? { didSet { layer?.backgroundColor = backgroundColor?.cgColor } }
    var stringValue = "" {
        didSet {
            guard stringValue != oldValue else { return }
            invalidateIntrinsicContentSize(); needsDisplay = true
        }
    }
    private var textFont: NSFont { font ?? NSFont.systemFont(ofSize: 10) }
    private var textSize: NSSize { (stringValue as NSString).size(withAttributes: [.font: textFont]) }
    override var intrinsicContentSize: NSSize { NSSize(width: ceil(textSize.width) + 4, height: ceil(textSize.height)) }
    convenience init(labelWithString string: String) {
        self.init(frame: .zero)
        stringValue = string
    }
    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    #if APP_CHECKS
    func checkTextFits() {
        precondition(bounds.width - 8 >= ceil(textSize.width), "The complete time must fit inside its label")
    }
    #endif
    override func draw(_ dirtyRect: NSRect) {
        // Draw this tiny passive label directly: no NSTextField cell sizing or
        // truncation state can turn a freshly updated timestamp into an ellipse.
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineBreakMode = .byTruncatingMiddle
        let rect = NSRect(x: 4, y: (bounds.height - textSize.height) / 2 - 0.5,
                          width: max(0, bounds.width - 8), height: textSize.height)
        (stringValue as NSString).draw(in: rect, withAttributes: [.font: textFont, .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph])
    }
}

@MainActor final class PassiveLCDLabel: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

@MainActor private final class LCDArtworkPlaceholder: NSImageView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

@MainActor final class LCDArtworkButton: NSButton {
    private(set) var displayedArtworkKey: String?
    func showArtwork(_ image: NSImage?, key: String?) {
        let identity = image == nil ? nil : key
        guard displayedArtworkKey != identity else { return }
        displayedArtworkKey = identity
        fillsArtwork = image != nil; self.image = image; needsDisplay = true
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let fade = CATransition(); fade.type = .fade; fade.duration = 0.20
            layer?.add(fade, forKey: kCATransition)
        }
    }
    #if APP_CHECKS
    static func checkTransitions(in host: NSView, behind cover: NSView) {
        let view = LCDArtworkButton(frame: NSRect(x: 0, y: 0, width: 41, height: 41))
        host.addSubview(view, positioned: .below, relativeTo: cover)
        defer { view.removeFromSuperview() }
        view.layoutSubtreeIfNeeded()
        precondition(view.layer != nil, "Artwork transitions require a live backing layer")
        let image = NSImage(size: NSSize(width: 2, height: 2), flipped: false) { rect in NSColor.red.setFill(); rect.fill(); return true }
        view.showArtwork(nil, key: nil)
        precondition(view.layer?.animation(forKey: kCATransition) == nil)
        view.showArtwork(image, key: "a")
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { precondition(view.layer?.animation(forKey: kCATransition) != nil) }
        view.layer?.removeAllAnimations(); view.showArtwork(image, key: "a")
        precondition(view.layer?.animation(forKey: kCATransition) == nil)
        view.showArtwork(image, key: "b")
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { precondition(view.layer?.animation(forKey: kCATransition) != nil) }
        view.showArtwork(nil, key: nil); view.layer?.removeAllAnimations(); view.showArtwork(nil, key: nil)
        precondition(view.layer?.animation(forKey: kCATransition) == nil && view.alphaValue == 1)
    }
    #endif
    private let placeholder = LCDArtworkPlaceholder()
    var fillsArtwork = false { didSet { placeholder.isHidden = fillsArtwork; needsDisplay = true } }
    override func mouseDown(with event: NSEvent) {
        guard isEnabled, let window else {
            window?.performDrag(with: event)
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
            sendAction(action, to: target)
        }
    }
    override init(frame: NSRect) {
        super.init(frame: frame); wantsLayer = true
        placeholder.isHidden = true; placeholder.setAccessibilityHidden(true)
        addSubview(placeholder)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() { super.layout(); placeholder.frame = bounds }
    override func draw(_ dirtyRect: NSRect) {
        guard fillsArtwork else {
            let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            (dark ? NSColor.white.withAlphaComponent(0.06) : NSColor.black.withAlphaComponent(0.05)).setFill()
            bounds.fill()
            NSGradient(
                starting: NSColor.white.withAlphaComponent(dark ? 0.09 : 0.28),
                ending: NSColor.black.withAlphaComponent(dark ? 0.14 : 0.08)
            )?.draw(in: bounds, angle: -90)
            AlbumArtwork.drawPlaceholderGlyph(in: bounds, dark: dark)
            return
        }
        guard let image, image.size.width > 0, image.size.height > 0 else { return }
        NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(rect: bounds).addClip()
        let scale = max(bounds.width / image.size.width, bounds.height / image.size.height)
        let rect = NSRect(x: (bounds.width - image.size.width * scale) / 2, y: (bounds.height - image.size.height * scale) / 2,
                          width: image.size.width * scale, height: image.size.height * scale)
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}
#endif
