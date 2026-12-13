#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import iPodKit
import MediaKit
import SwiftCrossUI

final class NeutralSidebarRow: NSTableRowView {
    /// Rows of a source-list table render through their layer (`updateLayer`) on recent macOS, which never
    /// calls the `draw…` overrides below. Asking for plain drawing makes the rows draw the selection and
    /// the drop highlight themselves.
    override var wantsUpdateLayer: Bool { false }
    var isMusicDropTarget = false { didSet { refreshFeedback() } }
    var isPressed = false { didSet { if oldValue != isPressed { refreshFeedback() } } }
    var suppressSelection = false { didSet { refreshFeedback() } }
    var isContextTarget = false { didSet { if oldValue != isContextTarget { needsDisplay = true } } }
    private var dropActive: Bool { isMusicDropTarget || isTargetForDropOperation }
    override var isEmphasized: Bool { get { false } set {} }
    override var isTargetForDropOperation: Bool { didSet { refreshFeedback() } }
    private func refreshFeedback() {
        needsDisplay = true
        for cell in subviews.compactMap({ $0 as? Sidebar.SidebarCell }) {
            cell.backgroundStyle = interiorBackgroundStyle
            cell.textField?.textColor = dropActive ? .alternateSelectedControlTextColor : nil
        }
    }
    override func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)
        if dropActive { drawHighlight(.controlAccentColor) }
        else if isPressed || (isSelected && !suppressSelection) {
            let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let color = sidebarSelectionRGBA(dark: dark)
            drawHighlight(NSColor(srgbRed: CGFloat(color.r) / 255, green: CGFloat(color.g) / 255,
                                  blue: CGFloat(color.b) / 255, alpha: color.alpha))
        }
    }
    override var interiorBackgroundStyle: NSView.BackgroundStyle {
        dropActive ? .emphasized : .normal
    }
    override func drawSelection(in dirtyRect: NSRect) {
        if dropActive { drawHighlight(.controlAccentColor) }
    }
    override var isSelected: Bool { didSet { if oldValue != isSelected { refreshFeedback() } } }
    override func drawDraggingDestinationFeedback(in dirtyRect: NSRect) {
        if dropActive { drawHighlight(.controlAccentColor) }
    }
    private static let highlightInset = NSSize(width: 10, height: 1)
    private static let highlightRadius = 6.0
    private func drawHighlight(_ color: NSColor) {
        color.setFill()
        // The system's own selection is inset 10 pt on each side of the row: same shape, whatever draws it.
        let rect = bounds.insetBy(dx: Self.highlightInset.width, dy: Self.highlightInset.height)
        NSBezierPath(roundedRect: rect, xRadius: Self.highlightRadius, yRadius: Self.highlightRadius).fill()
    }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard isContextTarget else { return }
        // The ring follows the highlight's shape, its line kept inside it.
        let w = ContextMenuRing.lineWidth
        let rect = bounds.insetBy(dx: Self.highlightInset.width + w / 2, dy: Self.highlightInset.height + w / 2)
        let ring = NSBezierPath(roundedRect: rect, xRadius: Self.highlightRadius - w / 2, yRadius: Self.highlightRadius - w / 2)
        ring.lineWidth = w
        NSColor.controlAccentColor.setStroke()
        ring.stroke()
    }
}

/// The Finder's eject button: `eject.fill`, dim at rest, brighter under the pointer, white while
/// held down. Ejects on release inside, like a button; the row isn't selected.
final class EjectButton: NSView {
    var action: () -> Void = {}
    var isBusy = false {
        didSet {
            guard oldValue != isBusy else { return }
            pressed = false
            image.image = isBusy
                ? systemSymbol("arrow.trianglehead.2.clockwise", description: "Syncing", pointSize: SidebarMetrics.ejectPointSize)
                    ?? systemSymbol("arrow.triangle.2.circlepath", description: "Syncing", pointSize: SidebarMetrics.ejectPointSize)
                : systemSymbol("eject.fill", description: "Eject", pointSize: SidebarMetrics.ejectPointSize)
            toolTip = isBusy ? "Syncing…" : "Eject"
            image.isHidden = isBusy
            syncGlyph.isHidden = !isBusy
            layoutSyncGlyph()
            if isBusy {
                let turn = CABasicAnimation(keyPath: "transform.rotation.z")
                turn.fromValue = 0
                turn.toValue = -Double.pi * 2
                turn.duration = 1
                turn.repeatCount = .infinity
                syncGlyph.add(turn, forKey: "syncRotation")
            } else {
                syncGlyph.removeAnimation(forKey: "syncRotation")
            }
            updateTint()
        }
    }
    var onAccent = false { didSet { updateTint() } }
    private let image = NSImageView()
    /// Owned layer, independent of AppKit's backing-layer origin and anchor conventions.
    private let syncGlyph = CALayer()
    private var hovering = false
    private var pressed = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        syncGlyph.name = "syncGlyph"
        syncGlyph.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        syncGlyph.isHidden = true
        layer?.addSublayer(syncGlyph)
        image.image = systemSymbol("eject.fill", description: "Eject", pointSize: SidebarMetrics.ejectPointSize)
        image.imageScaling = .scaleNone
        image.translatesAutoresizingMaskIntoConstraints = false
        addSubview(image)
        NSLayoutConstraint.activate([
            image.centerXAnchor.constraint(equalTo: centerXAnchor),
            image.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        toolTip = "Eject"
        updateTint()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        layoutSyncGlyph()
    }

    private func layoutSyncGlyph() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        syncGlyph.bounds = CGRect(x: 0, y: 0, width: SidebarMetrics.ejectSize, height: SidebarMetrics.ejectSize)
        syncGlyph.position = CGPoint(x: bounds.midX, y: bounds.midY)
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateTint()
    }

    /// Rasterize once on an icon/tint change, never on animation frames.
    private func updateSyncGlyph(tint: NSColor) {
        guard isBusy, let symbol = image.image else { return }
        let side = SidebarMetrics.ejectSize
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let pixels = Int(ceil(side * scale))
        guard let bitmap = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        bitmap.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: false)
        symbol.draw(in: NSRect(x: (side - symbol.size.width) / 2, y: (side - symbol.size.height) / 2,
            width: symbol.size.width, height: symbol.size.height))
        tint.setFill()
        NSRect(x: 0, y: 0, width: side, height: side).fill(using: .sourceIn)
        NSGraphicsContext.restoreGraphicsState()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        syncGlyph.contentsScale = scale
        syncGlyph.contents = bitmap.makeImage()
        CATransaction.commit()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true; updateTint() }
    override func mouseExited(with event: NSEvent) { hovering = false; updateTint() }

    /// Tracks the press here, so the outline view doesn't select the row.
    override func mouseDown(with event: NSEvent) {
        guard !isBusy else { return }
        pressed = true
        updateTint()
        while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let inside = bounds.contains(convert(next.locationInWindow, from: nil))
            if next.type == .leftMouseUp {
                pressed = false
                hovering = inside
                updateTint()
                if inside && !isBusy { action() }
                return
            }
            if pressed != inside {
                pressed = inside
                updateTint()
            }
        }
    }

    /// The Finder's own colors: translucent label colors, which take on the sidebar's material
    /// (#494949 at rest and #9FA4B9 under the pointer, measured in dark mode), then the text color.
    private func updateTint() {
        image.contentTintColor =
            onAccent ? (pressed || hovering ? .white : .alternateSelectedControlTextColor.withAlphaComponent(0.85))
            : pressed ? .labelColor
            : hovering ? .secondaryLabelColor
            : .tertiaryLabelColor
        updateSyncGlyph(tint: image.contentTintColor ?? .tertiaryLabelColor)
    }
}
#endif
