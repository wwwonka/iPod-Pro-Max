#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import Foundation
import MacTheme

/// A rail button that behaves like a Mac toolbar item: a short pause under the pointer, then a grey
/// plate fades in; while the mouse is held the glyph turns white and the plate deepens; released
/// inside, the action runs and the button takes the current page's tint. A track dropped on the
/// button gets its own tint. The effects are drawn here (the system's toolbar bezel didn't follow
/// the icons' shape), and nothing runs while the pointer is still.
final class RailButton: NSButton {
    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        if let rail = superview as? MediaRailView {
            rail.keyDown(with: event)
            return
        }
        super.keyDown(with: event)
    }
    /// During a sidebar swipe, how much of the lit tint this button's glyph has: 0 to 1. Nil outside a swipe,
    /// when the button draws its own plate. The colors never change, only these layers' opacity.
    private(set) var swipeWeight: Double?
    static let swipeKey = "swipeWeight"
    /// Only with Reduce Motion: otherwise the rail's one plate travels.
    let swipePlate = CALayer()
    /// The lit glyph, over the resting one.
    let swipeGlyph = NSImageView()
    private var swipeLayers: [CALayer] { [swipePlate, swipeGlyph.layer].compactMap { $0 } }

    func setSwipeWeight(_ weight: Double?, withPlate: Bool = false) {
        let switches = (weight == nil) != (swipeWeight == nil)
        swipeWeight = weight
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if switches, weight != nil {
            let saved = NSAppearance.current
            NSAppearance.current = effectiveAppearance
            swipePlate.backgroundColor = Self.overlay(MediaRailStyle.swipePlateOpacity).cgColor
            NSAppearance.current = saved
            swipeGlyph.image = symbolImage
        }
        swipeLayers.forEach { $0.removeAnimation(forKey: Self.swipeKey) }
        swipePlate.opacity = withPlate ? Float(weight ?? 0) : 0
        swipeGlyph.alphaValue = weight ?? 0
        if switches { refresh() }
        CATransaction.commit()
    }

    /// One animation, replaced by whatever comes next, on its way to the weight already set.
    func playSwipeWeights(_ values: [Double], at times: [NSNumber], duration: Double, withPlate: Bool) {
        guard values.contains(where: { $0 != values.last }) else { return }
        let play = CAKeyframeAnimation(keyPath: "opacity")
        play.values = values
        play.keyTimes = times
        play.calculationMode = .linear
        play.duration = duration
        swipeGlyph.layer?.add(play, forKey: Self.swipeKey)
        if withPlate { swipePlate.add(play, forKey: Self.swipeKey) }
    }
    var isCurrent = false {
        didSet {
            guard isCurrent != oldValue else { return }
            activated = false
            // The plate of the page being left fades out (quickly) instead of vanishing.
            refresh(animated: oldValue && !isCurrent)
        }
    }
    /// The toolbar-like plate settles gently in either direction, including when interrupted.
    static let hoverFadeIn = SymbolInteraction.hoverFadeIn
    static let hoverFadeOut = SymbolInteraction.hoverFadeOut
    /// Set when a click released inside: the button keeps its selected look until the selection
    /// catches up, so the glyph doesn't fall back to the hover color in between.
    private var activated = false { didSet { if activated != oldValue { refresh() } } }
    /// Set on every update of the rail: only a change redraws, or it would cut a fade short.
    var isDropTarget = false { didSet { if isDropTarget != oldValue { refresh() } } }

    /// Pause under the pointer before the hover plate starts to fade in.
    static let hoverDelay = 0.4
    /// The section's name, shown beside the button while the pointer rests on it (instead of a tooltip).
    var label = ""
    /// The library section this button opens (nil for the iPod button and "...").
    var item: SidebarItem?
    /// Called when the button is dragged: the rail runs the reordering until the mouse is released.
    var onReorder: ((RailButton) -> Void)?
    /// Runs once the pointer has rested on the button for the hover delay (the "..." menu opens here).
    var onHoverRest: (() -> Void)?
    /// After a press the name stays away until the pointer has left and come back.
    private var labelSuppressed = false
    /// Whether a click leaves the button lit until the selection catches up (not the "..." menu's).
    var litOnClick = true
    func clearActivation() { activated = false }
    /// A menu opened from this button has closed: the pointer may be anywhere (the exit event goes
    /// to the menu), so the button drops its hover until the pointer enters again.
    func endHover() {
        hoverWork?.cancel()
        activated = false
        labelSuppressed = false
        hoverRested = false
        hovering = false
    }
    /// The glyph is drawn by an image view of its own: it is the view that plays symbol effects
    /// (a button can't). The button itself draws no image.
    private let glyphView = NSImageView()
    private var appearing = false
    /// A menu opened from this button is showing: the button looks pressed, as if it had been clicked.
    var menuOpen = false { didSet { if menuOpen != oldValue { refresh(animated: true) } } }
    var symbolImage: NSImage? { didSet { glyphView.image = symbolImage } }

    override func layout() {
        super.layout()
        glyphView.frame = bounds
        swipeGlyph.frame = bounds
        ringLayer.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        swipePlate.frame = bounds
        CATransaction.commit()
    }
    /// The glyph view never takes the mouse: the button does.
    override func hitTest(_ point: NSPoint) -> NSView? {
        frame.insetBy(dx: -Self.hitPadding.width, dy: -Self.hitPadding.height).contains(point) ? self : nil
    }

    /// A section just pinned to the rail.
    func playAppear() {
        // A button that has just appeared isn't hovered, whatever the pointer's position (it may be
        // resting where the button lands).
        appearing = true
        hoverWork?.cancel()
        hoverRested = false
        hovering = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.appearing = false }
        RevealMac.play(on: self)
    }

    /// The "disappear" effect, as when a section is unpinned; `completion` runs once it has played.
    func playDisappear(completion: @escaping () -> Void) {
        if #available(macOS 14, *) {
            glyphView.addSymbolEffect(.disappear)
        } else {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                animator().alphaValue = 0
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { completion() }
    }
    private var hovering = false {
        didSet {
            guard hovering != oldValue else { return }
            refresh(animated: true)
            updateLabel()
        }
    }
    /// The pointer has stayed long enough to reveal the plate and name, or open the extras menu.
    /// Kept separate so a press can suppress the name without changing the plate's state.
    private var hoverRested = false {
        didSet {
            guard hoverRested != oldValue else { return }
            updateLabel()
        }
    }
    private var pressed = false {
        didSet {
            guard pressed != oldValue else { return }
            refresh(animated: false)
            updateLabel()
        }
    }
    /// The context menu covers the name: it fades out, as a Dock label does.
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        // A pending hover delay must never put the name over the menu.
        hoverWork?.cancel()
        contextMenuOpen = true
        labelSuppressed = true
        RailLabel.shared.fadeOut()
    }
    override func didCloseMenu(_ menu: NSMenu, with event: NSEvent?) {
        super.didCloseMenu(menu, with: event)
        contextMenuOpen = false
        labelSuppressed = false
    }
    /// The context menu is up: hover changes (the menu takes the pointer) don't reveal the name, and
    /// the button wears the accent ring.
    private var contextMenuOpen = false { didSet { if contextMenuOpen != oldValue { updateRing() } } }
    private let ringLayer = CALayer()
    private func updateRing() {
        let saved = NSAppearance.current
        NSAppearance.current = effectiveAppearance
        ringLayer.borderColor = NSColor.controlAccentColor.cgColor
        NSAppearance.current = saved
        CATransaction.begin()
        CATransaction.setAnimationDuration(contextMenuOpen ? 0 : ContextMenuRing.fadeOut)
        ringLayer.opacity = contextMenuOpen ? 1 : 0
        CATransaction.commit()
    }
    private func updateLabel() {
        if hovering && hoverRested && !pressed && !labelSuppressed && !contextMenuOpen, let window, !label.isEmpty {
            RailLabel.shared.show(label, besideScreenRect: window.convertToScreen(convert(bounds, to: nil)))
        } else if !hovering {
            // The pointer left: a moment's grace, so the next button's name replaces it with no gap.
            RailLabel.shared.scheduleHide()
        } else {
            RailLabel.shared.hide()
        }
    }
    private var hoverWork: DispatchWorkItem?

    override init(frame: NSRect) {
        super.init(frame: frame)
        isBordered = false
        imagePosition = .imageOnly
        setButtonType(.momentaryPushIn)
        wantsLayer = true
        layer?.cornerRadius = MediaRailMetrics.cornerRadius
        layer?.cornerCurve = .continuous
        glyphView.imageScaling = .scaleNone
        glyphView.imageAlignment = .alignCenter
        glyphView.wantsLayer = true
        addSubview(glyphView)
        swipeGlyph.imageScaling = .scaleNone
        swipeGlyph.imageAlignment = .alignCenter
        swipeGlyph.contentTintColor = .white
        swipeGlyph.wantsLayer = true
        swipeGlyph.alphaValue = 0
        swipeGlyph.setAccessibilityElement(false)
        addSubview(swipeGlyph)
        swipePlate.cornerRadius = MediaRailMetrics.cornerRadius
        swipePlate.cornerCurve = .continuous
        swipePlate.opacity = 0
        layer?.insertSublayer(swipePlate, at: 0)
        ringLayer.borderWidth = ContextMenuRing.lineWidth
        ringLayer.cornerRadius = MediaRailMetrics.cornerRadius
        ringLayer.cornerCurve = .continuous
        ringLayer.opacity = 0
        layer?.addSublayer(ringLayer)
    }

    /// The button reacts a little beyond its drawn plate: the gaps between two buttons belong to one
    /// or the other, so the pointer is never over none of them while it crosses the rail (the Dock's
    /// way). The plate itself keeps its size.
    private static let hitPadding = NSSize(width: 6, height: 4)
    var hitBounds: NSRect { bounds.insetBy(dx: -Self.hitPadding.width, dy: -Self.hitPadding.height) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: hitBounds, options: [.mouseEnteredAndExited, .activeInKeyWindow],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        // Like a toolbar's items: no hover, no name, while the window isn't the key one.
        guard isEnabled, !appearing, !contextMenuOpen, window?.isKeyWindow == true else { return }
        hoverWork?.cancel()
        let labelAlreadyActive = !label.isEmpty && RailLabel.shared.isActive
        // Moving from one named button to the next: the name is already up, so no pause.
        if labelAlreadyActive {
            hoverRested = true
            hovering = true
            return
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.contextMenuOpen else { return }
            self.hoverRested = true
            self.hovering = true
            self.onHoverRest?()
        }
        hoverWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.hoverDelay, execute: work)
    }

    override func mouseExited(with event: NSEvent) {
        hoverWork?.cancel()
        if !contextMenuOpen { labelSuppressed = false }
        activated = false
        hovering = false
        hoverRested = false
    }

    /// Tracks the press itself: white glyph and deeper plate while the pointer is inside, the action
    /// only when the button is released inside.
    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        hoverWork?.cancel()
        labelSuppressed = true
        hoverRested = false
        RailLabel.shared.hide()
        hovering = true
        pressed = true
        while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let inside = hitBounds.contains(convert(next.locationInWindow, from: nil))
            if next.type == .leftMouseUp {
                pressed = false
                hovering = inside
                if inside {
                    if litOnClick { activated = true }
                    sendAction(action, to: target)
                }
                return
            }
            // Dragging a library button picks it up, to put it elsewhere in the rail.
            if onReorder != nil, abs(next.locationInWindow.y - event.locationInWindow.y) > 4 {
                onReorder?(self)
                pressed = false
                if let window { hovering = hitBounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)) }
                return
            }
            pressed = inside
        }
        pressed = false
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refresh(animated: false)
    }

    override var isEnabled: Bool {
        didSet {
            glyphView.alphaValue = isEnabled ? 1 : 0.4
            if !isEnabled { hoverWork?.cancel(); hoverRested = false; hovering = false; pressed = false }
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    convenience init(title: String, target: AnyObject?, action: Selector?) {
        self.init(frame: .zero)
        self.title = title; self.target = target; self.action = action
    }

    private var observers: [NSObjectProtocol] = []
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        guard let window else { hovering = false; return }
        // A toolbar's items dim when their window isn't the key one; the rail does the same.
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification, MacWindowLifecycle.visualActivationDidChange] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if !window.isKeyWindow {
                        self.hoverWork?.cancel(); self.hoverRested = false; self.hovering = false; self.pressed = false
                    }
                    self.refresh()
                }
            })
        }
        refresh()
    }
    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    /// The toolbar's plate is a translucent overlay (white in dark mode, black in light), measured
    /// on a native item: 6.5 % under the pointer, 13 % while pressed. The background shows through.
    static func overlay(_ alpha: CGFloat) -> NSColor {
        NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return (dark ? NSColor.white : NSColor.black).withAlphaComponent(alpha)
        }
    }

    func refresh(animated: Bool = false) {
        let active = window.map { MacWindowLifecycle.shared.isWindowVisuallyActive($0) } ?? true
        let plate: NSColor
        let tint: NSColor
        if isDropTarget { plate = .controlAccentColor; tint = .white }
        else if (pressed || menuOpen) && active { plate = Self.overlay(0.13); tint = .white }
        else if swipeWeight != nil { plate = .clear; tint = active ? .secondaryLabelColor : NSColor.labelColor.withAlphaComponent(0.3) }
        else if (isCurrent || activated) && active { plate = Self.overlay(0.065); tint = .white }
        else if isCurrent { plate = NSColor.white.withAlphaComponent(0.08); tint = NSColor.labelColor.withAlphaComponent(0.35) }
        else if hovering && active { plate = Self.overlay(0.065); tint = .secondaryLabelColor }
        else if active { plate = .clear; tint = .secondaryLabelColor }
        else { plate = .clear; tint = NSColor.labelColor.withAlphaComponent(0.3) }
        contentTintColor = tint
        if animated, glyphView.contentTintColor != tint, let glyphLayer = glyphView.layer {
            // The glyph's color fades too (toward white when the button is pressed).
            let crossfade = CATransition()
            crossfade.type = .fade
            crossfade.duration = Self.hoverFadeIn
            glyphLayer.add(crossfade, forKey: "tintFade")
        }
        glyphView.contentTintColor = tint
        guard let layer else { return }
        // Resolve the dynamic color in this view's appearance, then fade to it like a toolbar item.
        var target = CGColor.clear
        let saved = NSAppearance.current
        NSAppearance.current = effectiveAppearance
        target = plate.cgColor
        NSAppearance.current = saved
        if animated {
            let fade = CABasicAnimation(keyPath: "backgroundColor")
            fade.fromValue = layer.presentation()?.backgroundColor ?? layer.backgroundColor
            fade.toValue = target
            // The native toolbar transition is quiet and nearly symmetrical in both directions.
            let arriving = target.alpha >= (layer.presentation()?.backgroundColor ?? layer.backgroundColor)?.alpha ?? 0
            fade.duration = arriving ? Self.hoverFadeIn : Self.hoverFadeOut
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(fade, forKey: "plateFade")
        } else {
            layer.removeAnimation(forKey: "plateFade")
        }
        layer.backgroundColor = target
    }
}
#endif
