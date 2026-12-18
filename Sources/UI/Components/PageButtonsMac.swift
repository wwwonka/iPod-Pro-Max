#if canImport(AppKitBackend)
import AppKit
import MacTheme

@MainActor func albumSymbol(_ name: String, size: CGFloat = 13, weight: NSFont.Weight = .semibold) -> NSImage? {
    guard #available(macOS 11, *) else { return nil }
    return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: weight))
}

@MainActor func symbol(_ name: String, size: CGFloat = 13, weight: NSFont.Weight = .semibold) -> NSImage? {
    albumSymbol(name, size: size, weight: weight)
}

/// Play and Shuffle: a small filled pill in the album's colour, with a symbol and a title.
@MainActor final class PillButton: NSButton {
    var tint: NSColor = .controlAccentColor { didSet { needsDisplay = true } }
    private var hovered = false
    private var area: NSTrackingArea?
    init(title: String, symbolName: String) {
        super.init(frame: .zero)
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 5
        image = symbol(symbolName, size: 11, weight: .bold)
        image?.isTemplate = true
        contentTintColor = .white
        imagePosition = .imageLeading
        imageHugsTitle = true
        attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.white,
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
    override var intrinsicContentSize: NSSize {
        let content = super.intrinsicContentSize
        return NSSize(
            width: max(AlbumPageStyle.buttonMinWidth, ceil(content.width) + AlbumPageStyle.buttonHorizontalPadding),
            height: AlbumPageStyle.buttonHeight
        )
    }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        let base = tint.withAlphaComponent(isHighlighted ? 0.7 : 1)
        layer?.backgroundColor = (hovered && !isHighlighted ? base.blended(withFraction: 0.12, of: .white) ?? base : base).cgColor
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let next = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(next); area = next
    }
    override func mouseEntered(with event: NSEvent) { hovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }
}

/// A round, quiet button ("…", ▶, 🔀), shared across album and artist headers.
@MainActor final class CircleButton: NSButton {
    /// When set, a filled disc in this colour with a white glyph, like the Play and Shuffle pills.
    var fill: NSColor? {
        didSet {
            contentTintColor = fill == nil ? baseTint : .white
            needsDisplay = true
        }
    }
    /// When set, the filled disc has this glyph cut out of it, so what is behind shows through.
    /// The button then has no `image` of its own, and no shadow to darken the hole.
    var knockout: NSImage? {
        didSet {
            // At once: the click that marks has just started a shadow fade, which would keep
            // painting under the hole until the next display, and after it.
            if knockout != nil { dropShadow() }
            needsDisplay = true
        }
    }
    private func dropShadow() {
        layer?.removeAnimation(forKey: "press")
        layer?.shadowOpacity = 0
        layer?.shadowPath = nil
    }
    private var baseTint: NSColor = .secondaryLabelColor
    private var hovered = false
    private var area: NSTrackingArea?
    init(symbolName: String, size: CGFloat = 13, tint: NSColor = .secondaryLabelColor) {
        super.init(frame: .zero)
        isBordered = false
        wantsLayer = true
        image = albumSymbol(symbolName, size: size, weight: .bold)
        contentTintColor = tint
        baseTint = tint
        imagePosition = .imageOnly
    }
    /// The radius follows the size: a button laid out while hidden would otherwise stay square.
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override var wantsUpdateLayer: Bool { true }
    /// Light resting shadow so action buttons stay crisp over light and glass headers.
    private static let restingShadow: Float = 0.08
    private var pressed = false
    override var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            hovered = false
            pressed = false
            layer?.removeAnimation(forKey: "press")
            needsDisplay = true
        }
    }
    override func highlight(_ flag: Bool) {
        guard isEnabled else { return }
        super.highlight(flag)
        guard flag != pressed, let layer else { return }
        pressed = flag
        needsDisplay = true
        guard knockout == nil else { return }
        let target: Float = flag ? 0.06 : Self.restingShadow
        let fade = CABasicAnimation(keyPath: "shadowOpacity")
        fade.fromValue = layer.presentation()?.shadowOpacity ?? layer.shadowOpacity
        fade.toValue = target
        fade.duration = flag ? 0.08 : 0.22
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.shadowOpacity = target
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { layer.add(fade, forKey: "press") }
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsDisplay = true
    }
    /// A disc of `color` with `glyph` erased from its middle.
    static func knockoutImage(size: NSSize, color: NSColor, glyph: NSImage) -> NSImage {
        NSImage(size: size, flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect).fill()
            let mark = glyph.size
            glyph.draw(in: NSRect(x: rect.midX - mark.width / 2, y: rect.midY - mark.height / 2, width: mark.width, height: mark.height),
                       from: .zero, operation: .destinationOut, fraction: 1)
            return true
        }
    }
    override func updateLayer() {
        layer?.masksToBounds = false
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowRadius = 4
        layer?.shadowOffset = CGSize(width: 0, height: -2)
        if !pressed { layer?.shadowOpacity = Self.restingShadow }
        layer?.shadowPath = CGPath(ellipseIn: bounds, transform: nil)
        layer?.cornerRadius = bounds.height / 2
        if !isEnabled {
            layer?.shadowOpacity = 0
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.05).cgColor
        } else if let fill {
            let base = fill.withAlphaComponent(isHighlighted ? 0.7 : 1)
            layer?.backgroundColor = (hovered && !isHighlighted ? base.blended(withFraction: 0.12, of: .white) ?? base : base).cgColor
        } else {
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(isHighlighted ? 0.16 : hovered ? 0.12 : 0.07).cgColor
        }
        cutOutGlyph()
    }
    /// Moves the disc from the layer's fill to its contents, with the glyph erased.
    private func cutOutGlyph() {
        guard let layer else { return }
        guard let knockout, isEnabled, fill != nil, !bounds.isEmpty, let filled = layer.backgroundColor,
              // Resolved now, under this view's appearance: the image draws later.
              let color = NSColor(cgColor: filled) else { layer.contents = nil; return }
        let scale = window?.backingScaleFactor ?? 2
        layer.backgroundColor = nil
        dropShadow()
        layer.contentsScale = scale
        layer.contents = Self.knockoutImage(size: bounds.size, color: color, glyph: knockout).layerContents(forContentsScale: scale)
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let next = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(next); area = next
    }
    override func mouseEntered(with event: NSEvent) { if isEnabled { hovered = true; needsDisplay = true } }
    override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }
}

/// A label whose parts can be links: each underlines under the pointer and opens on click
/// (a service playlist's name and its owner). Without links it is a plain label.
final class LinkLabel: NSTextField {
    var links: [(range: NSRange, url: URL)] = [] { didSet { window?.invalidateCursorRects(for: self); hovered = nil } }
    private var base = NSAttributedString()
    private var hovered: Int? { didSet { if hovered != oldValue { restyle() } } }
    private var tracking: NSTrackingArea?

    func setText(_ text: NSAttributedString) { base = text; hovered = nil; attributedStringValue = text }

    /// The link under a point, laid out as the field draws its single line.
    private func linkIndex(at point: NSPoint) -> Int? {
        guard !links.isEmpty, let cell else { return nil }
        let rect = cell.drawingRect(forBounds: bounds)
        let storage = NSTextStorage(attributedString: attributedStringValue)
        let layout = NSLayoutManager(); storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: rect.width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 2; container.maximumNumberOfLines = maximumNumberOfLines
        layout.addTextContainer(container)
        let local = NSPoint(x: point.x - rect.minX, y: isFlipped ? point.y - rect.minY : rect.maxY - point.y)
        var fraction: CGFloat = 0
        let glyph = layout.glyphIndex(for: local, in: container, fractionOfDistanceThroughGlyph: &fraction)
        guard layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).contains(local) else { return nil }
        let char = layout.characterIndexForGlyph(at: glyph)
        return links.firstIndex { NSLocationInRange(char, $0.range) }
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area); tracking = area
    }
    override func mouseMoved(with event: NSEvent) {
        hovered = linkIndex(at: convert(event.locationInWindow, from: nil))
        (hovered == nil ? NSCursor.arrow : NSCursor.pointingHand).set()
    }
    override func mouseExited(with event: NSEvent) { hovered = nil; NSCursor.arrow.set() }
    override func mouseDown(with event: NSEvent) {
        guard let index = linkIndex(at: convert(event.locationInWindow, from: nil)) else { super.mouseDown(with: event); return }
        NSWorkspace.shared.open(links[index].url)
    }
    override func hitTest(_ point: NSPoint) -> NSView? { links.isEmpty ? nil : super.hitTest(point) }
    private func restyle() {
        guard base.length > 0 else { return }
        let text = NSMutableAttributedString(attributedString: base)
        if let hovered, links.indices.contains(hovered) {
            text.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: links[hovered].range)
        }
        attributedStringValue = text
    }
}
#endif
