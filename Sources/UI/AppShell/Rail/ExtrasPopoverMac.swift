#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import Foundation
import SwiftCrossUI

/// A row of the "…" menu: the section's icon and name, and a small pin button at the right. Drawn
/// here (a menu item with a view loses the system's highlight), in the system's selection color.
@MainActor
final class ExtraMenuRow: NSView {
    var onOpen: () -> Void = {}
    var onTogglePin: (Bool) -> Void = { _ in }
    private var pinned: Bool
    private let icon = NSImageView()
    private let title: NSTextField
    private let pin = NSButton()
    private var highlighted = false { didSet { if highlighted != oldValue { restyle() } } }

    private let symbolName: String

    init(section: SidebarItem, pinned: Bool, fontSize: CGFloat, titleWidth: CGFloat) {
        self.pinned = pinned
        symbolName = section.icon
        title = NSTextField(labelWithString: section.railName)
        // icon column, the widest name, a short gap, the pin.
        super.init(frame: NSRect(x: 0, y: 0, width: 46 + titleWidth + 14 + 22 + 12, height: 32))
        icon.frame = NSRect(x: 14, y: 6, width: 22, height: 20)
        title.font = .menuFont(ofSize: fontSize)
        title.sizeToFit()
        title.frame.origin = NSPoint(x: 46, y: (bounds.height - title.frame.height) / 2)
        pin.isBordered = false
        pin.imagePosition = .imageOnly
        pin.target = self; pin.action = #selector(togglePin)
        pin.frame = NSRect(x: bounds.width - 31, y: 6, width: 22, height: 20)
        pin.autoresizingMask = [.minXMargin]
        pin.setAccessibilityLabel("Pin to Sidebar")
        [icon, title, pin].forEach(addSubview)
        restyle()
    }
    required init?(coder: NSCoder) { fatalError() }

    /// A dynamic color as it looks in this view's appearance (the menu's own, not the app's).
    private func resolved(_ color: NSColor) -> NSColor {
        let saved = NSAppearance.current
        NSAppearance.current = effectiveAppearance
        defer { NSAppearance.current = saved }
        return color.usingColorSpace(.sRGB) ?? color
    }

    /// A symbol that carries its color itself: a template image's tint is ignored in a menu, which
    /// drew the pin black.
    private func symbol(_ name: String, size: Double, color: NSColor) -> NSImage? {
        let image = systemSymbol(name, description: nil, pointSize: size)
        if #available(macOS 12, *) {
            return image?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: .regular)
                .applying(.init(paletteColors: [resolved(color)])))
        }
        return image
    }

    private func restyle() {
        icon.image = symbol(symbolName, size: 16, color: highlighted ? .white : .labelColor)
        title.textColor = highlighted ? .white : .labelColor
        // The gray of the system's secondary controls; white on the selection.
        pin.image = symbol(pinned ? "pin.fill" : "pin", size: 11, color: highlighted ? .white : .secondaryLabelColor)
            .map { rotated($0, clockwiseDegrees: 30) }
        needsDisplay = true
    }

    private func rotated(_ source: NSImage, clockwiseDegrees: CGFloat) -> NSImage {
        let side = ceil(max(source.size.width, source.size.height) * 1.4)
        let result = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSGraphicsContext.saveGraphicsState()
            let transform = NSAffineTransform()
            transform.translateX(by: rect.midX, yBy: rect.midY)
            transform.rotate(byDegrees: -clockwiseDegrees)
            transform.translateX(by: -source.size.width / 2, yBy: -source.size.height / 2)
            transform.concat()
            source.draw(in: NSRect(origin: .zero, size: source.size))
            NSGraphicsContext.restoreGraphicsState()
            return true
        }
        result.accessibilityDescription = source.accessibilityDescription
        return result
    }

    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); restyle() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); restyle() }

    @objc private func togglePin() {
        pinned.toggle()
        restyle()
        onTogglePin(pinned)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        // `.activeAlways`: the menu's panel never becomes key, so a key-window area never fired.
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
    override func mouseEntered(with event: NSEvent) { highlighted = true }
    override func mouseExited(with event: NSEvent) { highlighted = false }

    override func draw(_ dirtyRect: NSRect) {
        guard highlighted else { return }
        NSColor.selectedContentBackgroundColor.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 5, dy: 1), xRadius: 6, yRadius: 6).fill()
    }

    /// Releasing on the row (not on the pin) opens the section and closes the menu.
    override func mouseUp(with event: NSEvent) {
        guard !pin.frame.contains(convert(event.locationInWindow, from: nil)) else { return }
        let open = onOpen
        DispatchQueue.main.async { open() }
    }
}

/// The "..." button's menu, in a panel of its own so it can behave like the Dock's: it fades out when
/// the pointer leaves it and the button, and when a click lands outside it (a system menu leaves at
/// once, and only on a click). Closes with Escape too.
@MainActor
final class ExtrasPopover {
    private let panel: NSPanel
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []
    private var watcher: Timer?
    private var dismissing = false
    private var outsideSince: Date?
    private let anchor: NSRect
    /// Runs as soon as the menu starts to leave, so the button's highlight fades with it.
    var onDismiss: () -> Void = {}

    /// `anchor` is the button's rect on screen; the menu opens to its right, its top at the button's middle.
    init(rows: [ExtraMenuRow], anchor: NSRect) {
        self.anchor = anchor
        let pad: CGFloat = 5, rowHeight: CGFloat = 32
        let width = rows.first?.frame.width ?? 200
        let size = NSSize(width: width, height: CGFloat(rows.count) * rowHeight + 2 * pad)
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
        let glass = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        glass.material = .menu
        glass.blendingMode = .behindWindow
        glass.state = .active
        let radius: CGFloat = 10
        let mask = NSImage(size: NSSize(width: radius * 2 + 1, height: radius * 2 + 1), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        mask.resizingMode = .stretch
        glass.maskImage = mask
        for (index, row) in rows.enumerated() {
            row.frame.origin = NSPoint(x: 0, y: size.height - pad - CGFloat(index + 1) * rowHeight)
            glass.addSubview(row)
        }
        panel.contentView = glass
        panel.setFrameTopLeftPoint(NSPoint(x: anchor.maxX + MediaRailMetrics.floatingPanelOffset, y: anchor.midY))
    }

    func show() {
        panel.orderFrontRegardless()
        // Switching app (⌘Tab, the app switcher, a click in the Dock) closes it at once: a menu
        // never stays above the other apps.
        let resign = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismiss(fade: false) }
        }
        observers.append(resign)
        panel.invalidateShadow()
        // Clicks outside close it: ours are swallowed (they only close it), the other apps' just seen.
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown], handler: { [weak self] event in
            MainActor.assumeIsolated { () -> NSEvent? in
                guard let self else { return event }
                if event.type == .keyDown {
                    if event.keyCode == 53 { self.dismiss(); return nil }
                    return event
                }
                if event.window === self.panel { return event }
                self.dismiss()
                return nil
            }
        }) { monitors.append(local) }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown], handler: { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.dismiss() } }
        }) { monitors.append(global) }
        // Leaves when the pointer rests outside the menu and the button; a short grace lets it cross
        // from one to the other along a diagonal. Lives only as long as the menu.
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.dismissing else { return }
                let pointer = NSEvent.mouseLocation
                if self.anchor.insetBy(dx: -6, dy: -6).contains(pointer) || self.panel.frame.insetBy(dx: -6, dy: -6).contains(pointer) {
                    self.outsideSince = nil
                    return
                }
                let since = self.outsideSince ?? Date()
                self.outsideSince = since
                if Date().timeIntervalSince(since) > 0.25 { self.dismiss() }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        watcher = timer
    }

    func dismiss(fade: Bool = true) {
        guard !dismissing else { return }
        dismissing = true
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        watcher?.invalidate()
        onDismiss()
        guard fade else { panel.orderOut(nil); return }
        NSAnimationContext.runAnimationGroup({ [panel] context in
            context.duration = 0.15
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        }, completionHandler: { [panel] in
            panel.orderOut(nil)
        })
    }
}
#endif
