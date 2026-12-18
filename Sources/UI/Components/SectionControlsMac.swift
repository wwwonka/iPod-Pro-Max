import AppLogic
import Foundation
import MacTheme

#if canImport(AppKitBackend)
import AppKit

/// A button of a section's controls: flat, with a highlight whose top right corner can follow the panel's.
@MainActor
class SectionBarButtonMac: NSButton {
    var inTopRightPanelCorner = false { didSet { needsDisplay = true } }
    var panelRadius: CGFloat = 0 { didSet { needsDisplay = true } }
    private(set) var hovered = false
    private var trackingAreaRef: NSTrackingArea?
    private let width: CGFloat

    init(width: CGFloat) {
        self.width = width
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: SectionControlsStyle.height))
        isBordered = false
        title = ""
        imagePosition = .noImage
        setButtonType(.momentaryChange)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: width, height: SectionControlsStyle.height) }
    override var isFlipped: Bool { true }
    /// The symbols are part of the button: a click on one is a click on it.
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    var corners: SectionControlsStyle.Corners {
        SectionControlsStyle.corners(inTopRightPanelCorner: self is SectionLoupeButtonMac ? false : inTopRightPanelCorner, panelRadius: panelRadius)
    }

    override func draw(_ dirtyRect: NSRect) {
        let alpha = isHighlighted ? SectionControlsStyle.pressFill : hovered ? SectionControlsStyle.hoverFill : 0
        guard alpha > 0, let context = NSGraphicsContext.current?.cgContext else { return }
        context.addPath(SectionControlsStyle.path(in: bounds, corners: corners))
        context.setFillColor(NSColor.labelColor.withAlphaComponent(alpha).cgColor)
        context.fillPath()
    }

    func updateTint() {}

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        trackingAreaRef = area
    }
    override func mouseEntered(with event: NSEvent) { setHovered(true) }
    override func mouseExited(with event: NSEvent) { setHovered(false) }
    private func setHovered(_ value: Bool) {
        hovered = value
        updateTint()
        needsDisplay = true
    }
}

/// The closed `Filter`: a loupe.
@MainActor
final class SectionLoupeButtonMac: SectionBarButtonMac {
    private let iconView = NSImageView()

    init() {
        super.init(width: SectionControlsStyle.loupeWidth)
        iconView.image = systemSymbol("magnifyingglass", description: SectionFilter.label, pointSize: SectionControlsStyle.fieldSymbolSize)
        iconView.imageScaling = .scaleNone
        addSubview(iconView)
        toolTip = SectionFilter.label
        setAccessibilityLabel(SectionFilter.label)
        updateTint()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        iconView.frame = bounds
    }
    override func updateTint() { iconView.contentTintColor = hovered ? .labelColor : .secondaryLabelColor }
}

/// The open `Filter`: an accented field with its clear button.
@MainActor
final class SectionFilterFieldMac: NSView {
    private final class Cell: NSSearchFieldCell {
        override func draw(withFrame frame: NSRect, in controlView: NSView) {
            drawInterior(withFrame: frame, in: controlView)
        }
        /// Centred on the loupe's line.
        override func searchTextRect(forBounds rect: NSRect) -> NSRect {
            super.searchTextRect(forBounds: rect).offsetBy(dx: 0, dy: SectionControlsStyle.fieldTextOffset)
        }
        // Without a bezel AppKit edits over the loupe: keep the text where it is drawn.
        override func edit(withFrame rect: NSRect, in controlView: NSView, editor: NSText, delegate: Any?, event: NSEvent?) {
            super.edit(withFrame: searchTextRect(forBounds: rect), in: controlView, editor: editor, delegate: delegate, event: event)
        }
        override func select(withFrame rect: NSRect, in controlView: NSView, editor: NSText, delegate: Any?, start: Int, length: Int) {
            super.select(withFrame: searchTextRect(forBounds: rect), in: controlView, editor: editor, delegate: delegate, start: start, length: length)
        }
    }
    private final class Surface: NSSearchField {
        private let nativeCell = NSSearchFieldCell(textCell: "")
        override init(frame: NSRect) {
            super.init(frame: frame)
            cell = nativeCell
            isEditable = false
            isSelectable = false
            focusRingType = .none
            nativeCell.controlSize = .small
            nativeCell.searchButtonCell = nil
            nativeCell.cancelButtonCell = nil
            nativeCell.placeholderString = " " // empty would draw the system's "Search"
        }
        required init?(coder: NSCoder) { fatalError() }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    private final class Placeholder: NSTextField {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    final class Field: NSSearchField {
        var onEndEditing: () -> Void = {}
        var onWillFocus: () -> Void = {}
        override func becomeFirstResponder() -> Bool {
            onWillFocus()
            return super.becomeFirstResponder()
        }
        override func textDidEndEditing(_ notification: Notification) {
            super.textDidEndEditing(notification)
            onEndEditing()
        }
    }
    let field = Field()
    private let surface = Surface()
    private let placeholder = Placeholder(labelWithString: SectionFilter.label)

    func updatePlaceholder() { placeholder.isHidden = !field.stringValue.isEmpty }

    func animateArrival(reduced: Bool) {
        let duration = reduced ? ViewTransitionTiming.reducedFade : SectionControlsStyle.fieldSurfaceFade
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = duration
        surface.layer?.add(fade, forKey: "surfaceArrival")
        let text = CABasicAnimation(keyPath: "opacity")
        text.fromValue = 0
        text.toValue = 1
        text.duration = reduced ? ViewTransitionTiming.reducedFade : SectionControlsStyle.placeholderFade
        text.beginTime = CACurrentMediaTime() + (reduced ? 0 : SectionControlsStyle.placeholderDelay)
        text.fillMode = .backwards
        placeholder.layer?.add(text, forKey: "placeholderArrival")
    }
    // Native NSSearchField owns the clear action and search glyph.
    var inTopRightPanelCorner = false
    var panelRadius: CGFloat = 0
    override init(frame: NSRect) {
        super.init(frame: frame)
        field.cell = Cell(textCell: "")
        field.isEditable = true
        field.isSelectable = true
        field.controlSize = .small
        field.font = .systemFont(ofSize: SectionControlsStyle.fieldFontSize)
        field.focusRingType = .none
        field.placeholderString = " " // `placeholder` draws ours
        field.setAccessibilityLabel(SectionFilter.label)
        field.sendsSearchStringImmediately = true
        surface.wantsLayer = true
        placeholder.wantsLayer = true
        placeholder.font = field.font
        placeholder.textColor = .placeholderTextColor
        surface.setAccessibilityElement(false)
        placeholder.setAccessibilityElement(false)
        addSubview(surface)
        addSubview(field)
        addSubview(placeholder)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func layout() {
        super.layout()
        field.frame = NSRect(x: 0, y: 0, width: bounds.width, height: SectionControlsStyle.fieldHeight)
        surface.frame = field.frame
        placeholder.frame = NSRect(x: SectionControlsStyle.placeholderX, y: 2,
                                   width: max(0, bounds.width - 40), height: 15)
    }
}

/// A section's `[counter] [☰ ⌄] [🔍]`: the filter and sort menu, and the `Filter` field the loupe opens.
/// Right aligned in whatever frame it is given; its width follows the counter and the field.
@MainActor
final class SectionControlsMac: NSView, NSSearchFieldDelegate {
    let menuButton = AlbumFilterButtonMac()
    let loupe = SectionLoupeButtonMac()
    let filterView = SectionFilterFieldMac()
    let counterClip = NSView()
    let counterLabel = NSTextField(labelWithString: "")
    private var onText: (String) -> Void = { _ in }
    private var session = SectionFilterSession()
    private var releasingFocus = false
    private(set) var isOpen = false
    /// Nil while the counter is hidden, or fading out.
    private(set) var counterText: String?
    private var counterWidth: CGFloat = 0
    private var counterGeneration = 0
    private var delivery: DispatchWorkItem?
    private weak var previousResponder: NSResponder?
    private var monitor: Any?

    var field: NSTextField { filterView.field }
    var inTopRightPanelCorner = false {
        didSet { loupe.inTopRightPanelCorner = inTopRightPanelCorner; filterView.inTopRightPanelCorner = inTopRightPanelCorner }
    }
    var panelRadius: CGFloat = 0 {
        didSet { menuButton.panelRadius = panelRadius; loupe.panelRadius = panelRadius; filterView.panelRadius = panelRadius }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        counterLabel.font = .systemFont(ofSize: SectionControlsStyle.counterFontSize)
        counterLabel.textColor = .secondaryLabelColor
        counterLabel.lineBreakMode = .byClipping
        counterLabel.wantsLayer = true
        counterClip.wantsLayer = true
        counterClip.layer?.masksToBounds = true
        counterClip.addSubview(counterLabel)
        counterClip.isHidden = true
        filterView.isHidden = true
        filterView.field.delegate = self
        filterView.field.onEndEditing = { [weak self] in self?.apply(.blurred) }
        filterView.field.onWillFocus = { [weak self] in
            guard let self else { return }
            if !self.session.focused { self.previousResponder = self.window?.firstResponder }
            self.apply(.focused)
        }
        filterView.field.target = self
        filterView.field.action = #selector(searchAction)
        loupe.target = self
        loupe.action = #selector(openFilter)
        for view in [counterClip, menuButton, loupe, filterView] as [NSView] { addSubview(view) }
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { if let monitor { NSEvent.removeMonitor(monitor) } }

    override var isFlipped: Bool { true }

    override var intrinsicContentSize: NSSize {
        let trailing = isOpen ? SectionControlsStyle.fieldWidth : SectionControlsStyle.loupeWidth
        let counter = counterWidth > 0 ? counterWidth + SectionControlsStyle.counterGap : 0
        return NSSize(width: counter + SectionControlsStyle.menuWidth + SectionControlsStyle.gap + trailing,
                      height: SectionControlsStyle.height)
    }

    /// The bar or header holding these lays them out again when their width changes.
    private func resized() {
        invalidateIntrinsicContentSize()
        superview?.needsLayout = true
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let height = SectionControlsStyle.height
        let trailingWidth = isOpen ? SectionControlsStyle.fieldWidth : SectionControlsStyle.loupeWidth
        let trailing = NSRect(x: bounds.width - trailingWidth, y: 0, width: trailingWidth, height: height)
        (isOpen ? filterView : loupe).frame = trailing
        menuButton.frame = NSRect(x: trailing.minX - SectionControlsStyle.gap - SectionControlsStyle.menuWidth, y: 0,
                                  width: SectionControlsStyle.menuWidth, height: height)
        let clipWidth = counterWidth + SectionControlsStyle.counterGap
        counterClip.frame = NSRect(x: menuButton.frame.minX - clipWidth, y: 0, width: clipWidth, height: height)
        let labelHeight = ceil(counterLabel.cell?.cellSize.height ?? height)
        counterLabel.frame = NSRect(x: 0, y: ((height - labelHeight) / 2).rounded(.down), width: counterWidth, height: labelHeight)

    }

    /// The counter's and the gaps' places take no clicks.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self || hit === counterClip || hit === counterLabel ? nil : hit
    }

    // MARK: What the page says

    func show(_ controls: SectionControls) {
        onText = controls.onText
        if session.scope != controls.scope {
            counterGeneration &+= 1
            counterText = nil
            clearCounter()
        }
        setCounter(controls.counter)
        apply(.update(scope: controls.scope, text: controls.text, revision: controls.resetRevision))
    }

    private func apply(_ event: SectionFilterSession.Event) {
        let effects = session.handle(event)
        for effect in effects {
            switch effect {
            case .cancel:
                delivery?.cancel()
                delivery = nil
            case let .schedule(token, delay):
                let work = DispatchWorkItem { [weak self] in
                    MainActor.assumeIsolated { self?.apply(.elapsed(token)) }
                }
                delivery = work
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            case let .deliver(token, text):
                guard token.scope == session.scope else { continue }
                delivery = nil
                onText(text)
            case .focus:
                if field.currentEditor() == nil, window?.firstResponder !== field { previousResponder = window?.firstResponder }
                window?.makeFirstResponder(field)
            case let .releaseFocus(restore):
                if field.currentEditor() != nil {
                    let responder = restore && (previousResponder as? NSView)?.window === window ? previousResponder : nil
                    releasingFocus = true
                    window?.makeFirstResponder(responder)
                    releasingFocus = false
                }
            }
        }
        if field.stringValue != session.text { field.stringValue = session.text }
        filterView.updatePlaceholder()
        setOpen(session.isOpen)
    }

    // MARK: Counter

    /// Finite entrance; value changes keep their position and Reduce Motion uses only opacity.
    private func setCounter(_ text: String?) {
        guard let text else {
            guard counterText != nil else { return }
            counterText = nil
            counterGeneration &+= 1
            let generation = counterGeneration
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = SectionControlsStyle.counterFade
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                counterLabel.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.counterGeneration == generation else { return }
                    self.clearCounter()
                }
            })
            return
        }
        guard text != counterText else { return }
        counterText = text
        counterGeneration &+= 1
        // Still on screen, fading out or not: it just changes its words.
        let arriving = counterClip.isHidden
        counterLabel.alphaValue = 1
        counterLabel.stringValue = text
        // The cell's size, not the intrinsic one: the latter leaves out the label's own insets and clips.
        counterWidth = ceil(counterLabel.cell?.cellSize.width ?? 0)
        counterClip.isHidden = false
        resized()
        guard arriving else {
            counterLabel.layer?.removeAllAnimations()
            return
        }
        let slide = CABasicAnimation(keyPath: "transform.translation.x")
        slide.fromValue = SectionControlsStyle.counterTranslation
        slide.toValue = 0
        slide.duration = SectionControlsStyle.counterEntrance
        slide.timingFunction = motionCurve
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            counterLabel.layer?.add(slide, forKey: "entrance")
        }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? ViewTransitionTiming.reducedFade : SectionControlsStyle.counterOpacity
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        counterLabel.layer?.add(fade, forKey: "arrivalFade")
    }

    private func clearCounter() {
        counterLabel.layer?.removeAllAnimations()
        counterLabel.stringValue = ""
        counterLabel.alphaValue = 1
        counterClip.isHidden = true
        guard counterWidth != 0 else { return }
        counterWidth = 0
        resized()
    }

    // MARK: Field

    private var motionCurve: CAMediaTimingFunction {
        let c = ViewTransitionTiming.modalOpenCurve
        return CAMediaTimingFunction(controlPoints: Float(c.0), Float(c.1), Float(c.2), Float(c.3))
    }

    private func setOpen(_ open: Bool) {
        guard open != isOpen else { return }
        layoutSubtreeIfNeeded()
        let oldOrigin = frame.minX
        let moving: [NSView] = [menuButton, counterClip]
        let old = moving.map { $0.layer?.presentation()?.frame ?? $0.frame }
        let oldField = filterView.layer?.presentation()?.frame ?? (isOpen ? filterView.frame : loupe.frame)
        isOpen = open
        filterView.isHidden = !open
        loupe.isHidden = open
        resized()
        superview?.layoutSubtreeIfNeeded()
        layoutSubtreeIfNeeded()
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if open { filterView.updatePlaceholder(); filterView.animateArrival(reduced: reduced) }
        let duration = reduced ? ViewTransitionTiming.reducedFade : (open ? SectionControlsStyle.fieldOpen : SectionControlsStyle.fieldClose)
        for (index, view) in moving.enumerated() where !reduced {
            view.wantsLayer = true
            let animation = CABasicAnimation(keyPath: "position.x")
            animation.fromValue = old[index].midX + oldOrigin - frame.minX
            animation.toValue = view.frame.midX
            animation.duration = duration
            animation.timingFunction = motionCurve
            view.layer?.add(animation, forKey: "filterMovement")
        }
        let target: NSView = open ? filterView : loupe
        target.wantsLayer = true
        if !reduced {
            let group = CAAnimationGroup()
            let position = CABasicAnimation(keyPath: "position.x")
            position.fromValue = oldField.midX + oldOrigin - frame.minX
            position.toValue = target.frame.midX
            let width = CABasicAnimation(keyPath: "bounds.size.width")
            width.fromValue = oldField.width
            width.toValue = target.frame.width
            group.animations = [position, width]
            group.duration = duration
            group.timingFunction = motionCurve
            target.layer?.add(group, forKey: "filterExpansion")
        } else {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = duration
            target.layer?.add(fade, forKey: "filterFade")
        }
    }

    @objc func openFilter() {
        // Layout before taking focus, so the native field editor has its full width immediately.
        setOpen(true)
        superview?.layoutSubtreeIfNeeded()
        layoutSubtreeIfNeeded()
        apply(.activate)
    }

    func dismissFilter() { apply(.dismiss) }

    @objc private func searchAction() {
        guard !releasingFocus else { return }
        apply(field.stringValue.isEmpty ? .clear : .submit)
    }

    func controlTextDidChange(_ notification: Notification) {
        let typed = NSApplication.shared.currentEvent?.type == .keyDown
        let composing = (field.currentEditor() as? NSTextView)?.hasMarkedText() ?? false
        apply(.changed(field.stringValue, typed: typed, composing: composing))
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) || selector == #selector(NSResponder.complete(_:)) {
            apply(.dismiss)
            return true
        }
        if selector == #selector(NSResponder.insertNewline(_:)) {
            apply(.submit)
            return true
        }
        return false
    }

    // MARK: ⌥⌘F

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        } else if monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                let handled = MainActor.assumeIsolated { self?.handleShortcut(event) ?? false }
                return handled ? nil : event
            }
        }
    }

    /// ⌥⌘F opens the `Filter` of the section in front; ⌘F stays the window's search.
    func handleShortcut(_ event: NSEvent) -> Bool {
        guard let window, event.window === window,
              event.modifierFlags.intersection([.command, .option, .control, .shift]) == [.command, .option],
              event.charactersIgnoringModifiers?.lowercased() == "f", isReachable else { return false }
        openFilter()
        return true
    }

    /// On screen with nothing over it, such as an album page over its grid.
    var isReachable: Bool {
        guard let content = window?.contentView, !isHiddenOrHasHiddenAncestor else { return false }
        let target: NSView = isOpen ? filterView : loupe
        let centre = target.convert(NSPoint(x: target.bounds.midX, y: target.bounds.midY), to: content.superview)
        return content.hitTest(centre)?.isDescendant(of: self) == true
    }
}
#endif
