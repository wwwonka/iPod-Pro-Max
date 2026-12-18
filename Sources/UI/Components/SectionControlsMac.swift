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

/// The loupe, the same one open and closed. It takes no clicks: the button or the field below does.
@MainActor
final class SectionLoupeGlyphMac: NSImageView {
    init() {
        super.init(frame: .zero)
        image = systemSymbol("magnifyingglass", pointSize: SectionControlsStyle.fieldSymbolSize)
        imageScaling = .scaleNone
        wantsLayer = true
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The closed `Filter`: the button under the loupe.
@MainActor
final class SectionLoupeButtonMac: SectionBarButtonMac {
    var onTint: () -> Void = {}

    init() {
        super.init(width: SectionControlsStyle.loupeWidth)
        toolTip = SectionFilter.label
        setAccessibilityLabel(SectionFilter.label)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func updateTint() { onTint() }
}

/// The open `Filter`: an accented field with its clear button.
@MainActor
final class SectionFilterFieldMac: NSView {
    private final class Cell: NSSearchFieldCell {
        override func draw(withFrame frame: NSRect, in controlView: NSView) {
            drawInterior(withFrame: frame, in: controlView)
        }
        /// After the loupe, which isn't the cell's, and centred on its line.
        override func searchTextRect(forBounds rect: NSRect) -> NSRect {
            let native = super.searchTextRect(forBounds: rect)
            let x = rect.minX + SectionControlsStyle.fieldTextX
            return NSRect(x: x, y: native.minY + SectionControlsStyle.fieldTextOffset, width: max(0, native.maxX - x), height: native.height)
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
    // Native NSSearchField owns the clear action; `SectionLoupeGlyphMac` is its loupe.
    var inTopRightPanelCorner = false
    var panelRadius: CGFloat = 0
    override init(frame: NSRect) {
        super.init(frame: frame)
        field.cell = Cell(textCell: "")
        (field.cell as? NSSearchFieldCell)?.searchButtonCell = nil
        wantsLayer = true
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
    let glyph = SectionLoupeGlyphMac()
    private var openGeneration = 0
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
        loupe.onTint = { [weak self] in self?.updateGlyphTint() }
        for view in [counterClip, menuButton, loupe, filterView, glyph] as [NSView] { addSubview(view) }
        updateGlyphTint()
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
        let parts = SectionControlsLayout(open: isOpen)
        // The field keeps its place while it closes: both states are always laid out.
        for (view, part) in [(loupe, parts.loupe), (filterView, parts.field), (glyph, parts.glyph), (menuButton, parts.menu)] as [(NSView, CGRect)] {
            view.frame = part.offsetBy(dx: bounds.width, dy: 0)
        }
        let clipWidth = counterWidth + SectionControlsStyle.counterGap
        counterClip.frame = NSRect(x: menuButton.frame.minX - clipWidth, y: 0, width: clipWidth, height: height)
        let labelHeight = ceil(counterLabel.cell?.cellSize.height ?? height)
        counterLabel.frame = NSRect(x: 0, y: ((height - labelHeight) / 2).rounded(.down), width: counterWidth, height: labelHeight)

    }

    /// The counter's and the gaps' places take no clicks.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        if !isOpen, hit?.isDescendant(of: filterView) == true {
            // The closing field is still seen over the button, which is already the one to click.
            return loupe.hitTest(convert(point, from: superview))
        }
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

    private func updateGlyphTint() {
        glyph.contentTintColor = isOpen || loupe.hovered ? .labelColor : .secondaryLabelColor
    }

    private static let slideKey = "filterSlide"

    /// Where a part's right edge is seen, from the trailing edge, in the middle of a movement or not.
    private func seen(_ view: NSView) -> CGFloat {
        let moving = view.layer?.animation(forKey: Self.slideKey) != nil
        return (moving ? view.layer?.presentation()?.frame ?? view.frame : view.frame).maxX - bounds.width
    }

    private func setOpen(_ open: Bool) {
        guard open != isOpen else { return }
        layoutSubtreeIfNeeded()
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let moving: [NSView] = [glyph, menuButton, counterClip]
        let before = moving.map(seen)
        let glyphSeen = before[0] - SectionControlsStyle.loupeWidth
        let interrupted = !filterView.isHidden
        isOpen = open
        openGeneration &+= 1
        let generation = openGeneration
        filterView.isHidden = !open && reduced
        loupe.isHidden = open
        updateGlyphTint()
        resized()
        superview?.layoutSubtreeIfNeeded()
        layoutSubtreeIfNeeded()
        if open {
            filterView.updatePlaceholder()
            if !interrupted { filterView.animateArrival(reduced: reduced) }
        }
        guard !reduced else {
            filterView.layer?.mask = nil
            for view in [glyph, open ? filterView : loupe] as [NSView] {
                view.wantsLayer = true
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0
                fade.toValue = 1
                fade.duration = ViewTransitionTiming.reducedFade
                view.layer?.add(fade, forKey: "filterFade")
            }
            return
        }
        // Offsets from each part's resting place, so that nothing is left to correct when they end.
        func slide(from: CGFloat, to: CGFloat = 0) -> CABasicAnimation {
            let animation = CABasicAnimation(keyPath: "transform.translation.x")
            animation.fromValue = from
            animation.toValue = to
            animation.duration = open ? SectionControlsStyle.fieldOpen : SectionControlsStyle.fieldClose
            animation.timingFunction = motionCurve
            return animation
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.openGeneration == generation else { return }
                self.filterView.layer?.mask = nil
                self.filterView.isHidden = !self.isOpen
            }
        }
        for (view, x) in zip(moving, before) {
            view.wantsLayer = true
            view.layer?.add(slide(from: SectionControlsLayout.offset(seenAt: x, restingAt: view.frame.maxX - bounds.width)), forKey: Self.slideKey)
        }
        // The field stays in place; the loupe's trailing edge uncovers it, or covers it again.
        let mask = CALayer()
        mask.backgroundColor = .black
        let clear = SectionControlsStyle.fieldGlyphX + SectionControlsStyle.loupeWidth
        mask.frame = NSRect(x: clear, y: -4, width: filterView.bounds.width - clear, height: filterView.bounds.height + 8)
        let cover = slide(from: SectionControlsLayout.covered(glyphSeenAt: glyphSeen),
                          to: SectionControlsLayout.covered(glyphSeenAt: SectionControlsLayout(open: open).glyph.minX))
        cover.fillMode = .forwards
        cover.isRemovedOnCompletion = false
        filterView.layer?.mask = mask
        mask.add(cover, forKey: Self.slideKey)
        CATransaction.commit()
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
