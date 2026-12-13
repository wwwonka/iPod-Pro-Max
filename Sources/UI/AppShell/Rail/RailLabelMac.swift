#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import Foundation
import SwiftCrossUI

/// The two thin lines around the name's pill: black outside, a faint white one just inside.
final class LabelBorderView: NSView {
    var radius: CGFloat = 5
    private let outer = CALayer()
    private let inner = CALayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        // Layer borders are drawn on the display's pixel grid, so both lines stay crisp (a path
        // stroked at a fractional width blurred and made the corners uneven).
        outer.borderWidth = 1
        outer.borderColor = NSColor.black.withAlphaComponent(0.9).cgColor
        inner.borderWidth = 1
        inner.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        layer?.addSublayer(outer)
        layer?.addSublayer(inner)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isOpaque: Bool { false }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let scale = window?.backingScaleFactor ?? 2
        outer.contentsScale = scale; inner.contentsScale = scale
        outer.frame = bounds
        outer.cornerRadius = radius
        // Concentric with the outer line: one point in, one point less of radius.
        inner.frame = bounds.insetBy(dx: 1, dy: 1)
        inner.cornerRadius = max(radius - 1, 0)
        CATransaction.commit()
    }
}

/// The Dock's label: a small rounded pill that appears to the right of the item under the pointer,
/// in its own borderless window so it isn't clipped by the rail. Created once, shown only on hover.
@MainActor
final class RailLabel {
    static let shared = RailLabel()
    private let panel: NSPanel
    private let text = NSTextField(labelWithString: "")
    private let glass = NSVisualEffectView()

    private init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // No window shadow: its soft halo thickened the black line, most at the corners. The Dock's
        // label has just the line.
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
        glass.material = .underWindowBackground
        glass.blendingMode = .behindWindow
        glass.state = .active
        // Clipped by a mask image, not by the layer (which would switch the blur off), so the blur,
        // the border and the shadow all follow the rounded shape.
        let radius: CGFloat = 5  // a whole number of points, so the mask's corners stay sharp
        let mask = NSImage(size: NSSize(width: radius * 2 + 1, height: radius * 2 + 1), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        mask.resizingMode = .stretch
        glass.maskImage = mask
        // The Dock's label, measured on a screenshot of it: 14 pt regular text in a 28 pt pill.
        text.font = .systemFont(ofSize: 14, weight: .regular)
        text.textColor = .labelColor
        glass.addSubview(text)
        // The Dock's outline, measured on its label: a 1 pt black line at the edge, then a 1 pt
        // light line just inside it. Drawn over the glass, which keeps to the rounded shape.
        let container = NSView()
        glass.frame = container.bounds
        glass.autoresizingMask = [.width, .height]
        border.frame = container.bounds
        border.autoresizingMask = [.width, .height]
        border.radius = radius
        container.addSubview(glass)
        container.addSubview(border)
        panel.contentView = container
        // Whatever opened it (a button, the rail, the window): while a menu is up the name never
        // appears over it, even when a hover delay ends during the menu.
        let center = NotificationCenter.default
        center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.menuTracking = true; self?.hide() }
        }
        center.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.menuTracking = false }
        }
    }
    private var menuTracking = false

    private let border = LabelBorderView()

    func show(_ string: String, besideScreenRect rect: NSRect) {
        guard !menuTracking else { return }
        pendingHide?.cancel()
        // Cancels a fade under way (the animation's completion checks the token).
        fadeToken += 1
        panel.alphaValue = 1
        text.stringValue = string
        text.sizeToFit()
        let size = NSSize(width: text.frame.width + 30, height: text.frame.height + 11)
        text.frame.origin = NSPoint(x: 15, y: 5.5)
        // Overlapping the rail's edge by a few points (the button sits 8 pt inside it), so the name
        // reads as floating above everything.
        panel.setFrame(NSRect(x: rect.maxX + MediaRailMetrics.floatingPanelOffset,
                              y: rect.midY - size.height / 2, width: size.width, height: size.height), display: false)
        border.needsLayout = true
        panel.orderFrontRegardless()
        panel.invalidateShadow()
    }

    var isActive: Bool { panel.isVisible }
    private var pendingHide: DispatchWorkItem?

    private var fadeToken = 0

    func hide() {
        pendingHide?.cancel()
        fadeToken += 1
        panel.orderOut(nil)
        panel.alphaValue = 1
    }

    /// Hides unless another name is shown within a moment.
    func scheduleHide() {
        pendingHide?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.fadeOut() }
        pendingHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
    }

    /// The name fades away when the pointer has left the rail, or a context menu opens over it.
    func fadeOut() {
        fadeToken += 1
        let token = fadeToken
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.18
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.fadeToken == token else { return }
                self.panel.orderOut(nil)
                self.panel.alphaValue = 1
            }
        })
    }
}
#endif
