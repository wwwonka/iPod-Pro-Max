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

/// The one Back chevron of every collection page (album, playlist, subscription), Apple Music style:
/// the loupe's mirror image, with the same size and the same distance from its edge.
@MainActor
final class SectionBackButtonMac: SectionBarButtonMac {
    private let glyph = NSImageView()
    var onBack: () -> Void = {}

    init() {
        super.init(width: SectionControlsStyle.loupeWidth)
        glyph.image = systemSymbol("chevron.left", pointSize: 13)
        glyph.imageScaling = .scaleNone
        glyph.setAccessibilityElement(false)
        addSubview(glyph)
        identifier = NSUserInterfaceItemIdentifier("sectionBackButton")
        setAccessibilityElement(true)
        setAccessibilityLabel(AlbumPageText.back)
        toolTip = AlbumPageText.back
        isHidden = true
        target = self
        action = #selector(goBack)
        updateTint()
    }
    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    @objc private func goBack() { onBack() }

    private var visibilityGeneration = 0
    private var targetShown: Bool?
    var reducesMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// Shows or hides the chevron like SF Symbols' `.appear` / `.disappear` (scale and fade),
    /// at once with Reduce Motion or off screen.
    func setShown(_ shown: Bool, animated: Bool = true) {
        guard shown != (targetShown ?? !isHidden) else { return }
        targetShown = shown
        visibilityGeneration += 1
        let generation = visibilityGeneration
        wantsLayer = true
        guard animated, let layer, window?.isVisible == true,
              !reducesMotion() else {
            layer?.removeAllAnimations(); layer?.opacity = 1; layer?.transform = CATransform3DIdentity
            isHidden = !shown
            return
        }
        let small = Self.scaled(SectionControlsStyle.backAppearScale, in: bounds)
        let fade = CABasicAnimation(keyPath: "opacity")
        let scale = CABasicAnimation(keyPath: "transform")
        if shown {
            isHidden = false
            fade.fromValue = 0; fade.toValue = 1
            scale.fromValue = small; scale.toValue = CATransform3DIdentity
            layer.opacity = 1; layer.transform = CATransform3DIdentity
        } else {
            fade.fromValue = layer.presentation()?.opacity ?? 1; fade.toValue = 0
            scale.fromValue = CATransform3DIdentity; scale.toValue = small
            layer.opacity = 0; layer.transform = small
        }
        let group = CAAnimationGroup()
        group.animations = [fade, scale]
        group.duration = SectionControlsStyle.backAppearDuration
        let curve = SectionControlsStyle.backAppearCurve
        group.timingFunction = CAMediaTimingFunction(controlPoints: curve.0, curve.1, curve.2, curve.3)
        if !shown {
            group.delegate = AlbumAnimationCompletion { [weak self] in
                guard let self, self.visibilityGeneration == generation else { return }
                self.isHidden = true
                self.layer?.opacity = 1; self.layer?.transform = CATransform3DIdentity
            }
        }
        layer.add(group, forKey: "appear")
    }

    private static func scaled(_ factor: CGFloat, in bounds: NSRect) -> CATransform3D {
        var t = CATransform3DMakeTranslation(bounds.midX, bounds.midY, 0)
        t = CATransform3DScale(t, factor, factor, 1)
        return CATransform3DTranslate(t, -bounds.midX, -bounds.midY, 0)
    }

    override func layout() {
        super.layout()
        glyph.frame = NSRect(x: (bounds.width - 16) / 2, y: (bounds.height - 16) / 2, width: 16, height: 16)
    }
    override func updateTint() {
        glyph.contentTintColor = hovered ? .labelColor : .secondaryLabelColor
    }
}

/// The closed `Filter`: the button under the loupe.
@MainActor
final class SectionLoupeButtonMac: SectionBarButtonMac {
    var onTint: () -> Void = {}
    /// While the field comes back to it, the field is what is seen there.
    var holdsHighlight = false { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) { if !holdsHighlight { super.draw(dirtyRect) } }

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
        var isBlank = true
        override func draw(withFrame frame: NSRect, in controlView: NSView) {
            drawInterior(withFrame: frame, in: controlView)
        }
        /// After the loupe, which isn't the cell's, and centred on its line.
        override func searchTextRect(forBounds rect: NSRect) -> NSRect {
            let native = super.searchTextRect(forBounds: rect)
            let x = rect.minX + SectionControlsStyle.fieldTextX - (isBlank ? SectionControlsStyle.emptyCaretLead : 0)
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
    final class Placeholder: NSTextField {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    /// The text and the toolbar search's focus ring; the outline is `SectionFilterFieldMac`'s, which stays while the text travels.
    final class Field: NSSearchField {
        var onEndEditing: () -> Void = {}
        var onWillFocus: () -> Void = {}
        private var observers: [NSObjectProtocol] = []
        private var outlineView: NSView? { superview?.superview }
        /// The system draws its ring over any mask: it waits for the field to be uncovered.
        var holdsRing = false {
            didSet {
                guard holdsRing != oldValue else { return }
                focusRingType = holdsRing ? .none : .exterior
                cell?.focusRingType = focusRingType
                noteFocusRingMaskChanged()
            }
        }

        override var focusRingMaskBounds: NSRect { SearchFieldOutlineMac.isActive(window) ? bounds : .zero }
        override func drawFocusRingMask() {
            if SearchFieldOutlineMac.isActive(window) { SearchFieldOutlineMac.fillShape(bounds) }
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            for (name, object) in [(NSWindow.didBecomeKeyNotification, window), (NSWindow.didResignKeyNotification, window),
                                   (MacWindowLifecycle.visualActivationDidChange, nil)] as [(Notification.Name, Any?)] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.noteFocusRingMaskChanged()
                        self?.outlineView?.needsDisplay = true
                    }
                })
            }
        }
        deinit { observers.forEach(NotificationCenter.default.removeObserver) }
        override func becomeFirstResponder() -> Bool {
            onWillFocus()
            outlineView?.needsDisplay = true
            return super.becomeFirstResponder()
        }
        override func textDidEndEditing(_ notification: Notification) {
            super.textDidEndEditing(notification)
            outlineView?.needsDisplay = true
            onEndEditing()
        }
    }
    let field = Field()
    let placeholder = Placeholder(labelWithString: SectionFilter.label)

    private final class Content: NSView { override var isFlipped: Bool { true } }
    /// The text, apart from the outline: it alone is cut at the trailing edge while it travels.
    private let content = Content()
    /// The outline, anchored at its trailing edge.
    let outline = CALayer()

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        SearchFieldOutlineMac.style(outline, of: self, focused: field.currentEditor() != nil, active: SearchFieldOutlineMac.isActive(window))
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    func updatePlaceholder() {
        let blank = field.stringValue.isEmpty
        placeholder.isHidden = !blank
        guard let cell = field.cell as? Cell, cell.isBlank != blank else { return }
        cell.isBlank = blank
        // The editor was placed when the editing began.
        if let clip = field.currentEditor()?.superview as? NSClipView {
            let lead = SectionControlsStyle.emptyCaretLead
            clip.setFrameOrigin(NSPoint(x: clip.frame.minX + (blank ? -lead : lead), y: clip.frame.minY))
        }
        field.needsDisplay = true
    }

    /// The only moving parts: the outline's leading edge and the text, by the same distance as the loupe.
    var travelling: [(layer: CALayer, keyPath: String, value: (CGFloat) -> CGFloat)] {
        let width = bounds.width
        return [(outline, "bounds.size.width", { width - $0 })]
            + [placeholder, field].compactMap(\.layer).map { ($0, "transform.translation.x", { $0 }) }
    }

    func cutText(_ cut: Bool) {
        guard cut else { content.layer?.mask = nil; return }
        let mask = CAGradientLayer()
        mask.startPoint = CGPoint(x: 0, y: 0.5)
        mask.endPoint = CGPoint(x: 1, y: 0.5)
        mask.colors = [CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 0)]
        mask.locations = [0, NSNumber(value: Double(1 - SectionControlsStyle.fieldTextFade / max(1, bounds.width))), 1]
        mask.frame = content.bounds
        content.layer?.mask = mask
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
        field.focusRingType = .exterior
        field.cell?.focusRingType = .exterior
        field.placeholderString = " " // `placeholder` draws ours
        field.setAccessibilityLabel(SectionFilter.label)
        field.sendsSearchStringImmediately = true
        placeholder.wantsLayer = true
        field.wantsLayer = true
        placeholder.font = field.font
        placeholder.textColor = .placeholderTextColor
        placeholder.setAccessibilityElement(false)
        content.wantsLayer = true
        outline.anchorPoint = CGPoint(x: 1, y: 0)
        layer?.addSublayer(outline)
        addSubview(content)
        content.addSubview(field)
        content.addSubview(placeholder)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        outline.bounds = CGRect(origin: .zero, size: bounds.size)
        outline.position = CGPoint(x: bounds.width, y: 0)
        CATransaction.commit()
        content.frame = bounds
        field.frame = bounds
        placeholder.frame = NSRect(x: SectionControlsStyle.placeholderX, y: SectionControlsStyle.fieldTextOffset,
                                   width: max(0, bounds.width - 40), height: 15)
    }
}

/// A section's `[counter] [☰ ⌄] [🔍]`: the filter and sort menu, and the `Filter` field the loupe opens.
/// Right aligned in whatever frame it is given; its width follows the counter only.
@MainActor
final class SectionControlsMac: NSView, NSSearchFieldDelegate {
    let menuButton = AlbumFilterButtonMac()
    let loupe = SectionLoupeButtonMac()
    let filterView = SectionFilterFieldMac()
    let glyph = SectionLoupeGlyphMac()
    /// Counts openings and closings.
    private(set) var openGeneration = 0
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
            if !self.session.focused { self.rememberResponder() }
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
        let counter = counterWidth > 0 ? counterWidth + SectionControlsStyle.counterGap : 0
        return NSSize(width: counter + SectionControlsLayout.width,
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
                // Asked again while it has the keyboard, AppKit would end the editing first: an empty
                // field would close and open again under the clear button.
                if let editor = field.currentEditor(), window?.firstResponder === editor { continue }
                rememberResponder()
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

    /// Where the keyboard goes back to: never the field itself, which the clear button leaves and takes again.
    private func rememberResponder() {
        let responder = window?.firstResponder
        guard responder !== field, (responder as? NSTextView)?.delegate !== field else { return }
        previousResponder = responder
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
    private static let fadeKey = "filterFade"

    private func setOpen(_ open: Bool) {
        guard open != isOpen else { return }
        layoutSubtreeIfNeeded()
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        glyph.wantsLayer = true
        filterView.wantsLayer = true
        // Where everything is seen, from the trailing edge, in the middle of a movement or not.
        let parts: [NSView] = [glyph, menuButton, counterClip]
        let seen = parts.map { view -> CGFloat in
            view.wantsLayer = true
            let moving = view.layer?.animation(forKey: Self.slideKey) != nil
            return (moving ? view.layer?.presentation()?.frame ?? view.frame : view.frame).maxX - bounds.width
        }
        let glyphSeen = seen[0] - SectionControlsStyle.loupeWidth
        let opacity = filterView.isHidden ? 0 : filterView.layer?.presentation()?.opacity ?? 1
        isOpen = open
        openGeneration &+= 1
        let generation = openGeneration
        filterView.isHidden = !open && reduced
        loupe.isHidden = open
        updateGlyphTint()
        needsLayout = true
        layoutSubtreeIfNeeded()
        if open { filterView.updatePlaceholder() }
        filterView.field.holdsRing = !reduced
        loupe.holdsHighlight = !reduced
        guard !reduced else {
            filterView.cutText(false)
            for part in filterView.travelling { part.layer.removeAnimation(forKey: Self.slideKey) }
            for view in [glyph, open ? filterView : loupe] as [NSView] {
                view.wantsLayer = true
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0
                fade.toValue = 1
                fade.duration = ViewTransitionTiming.reducedFade
                view.layer?.add(fade, forKey: Self.fadeKey)
            }
            return
        }
        // Everything already has its final place: the offsets only lead to it.
        let duration = open ? SectionControlsStyle.fieldOpen : SectionControlsStyle.fieldClose
        let c = SectionControlsStyle.fieldCurve
        let curve = CAMediaTimingFunction(controlPoints: Float(c.0), Float(c.1), Float(c.2), Float(c.3))
        func animation(_ keyPath: String, from: CGFloat, to: CGFloat) -> CABasicAnimation {
            let animation = CABasicAnimation(keyPath: keyPath)
            animation.fromValue = from
            animation.toValue = to
            animation.duration = duration
            animation.timingFunction = curve
            animation.fillMode = .forwards
            animation.isRemovedOnCompletion = false
            return animation
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.openGeneration == generation else { return }
                self.filterView.isHidden = !self.isOpen
                self.filterView.field.holdsRing = false
                self.loupe.holdsHighlight = false
                self.filterView.cutText(false)
                self.filterView.layer?.removeAnimation(forKey: Self.fadeKey)
                for part in self.filterView.travelling { part.layer.removeAnimation(forKey: Self.slideKey) }
            }
        }
        func slide(_ view: NSView, from offset: CGFloat) {
            let slide = animation("transform.translation.x", from: offset, to: 0)
            slide.isRemovedOnCompletion = true
            view.layer?.add(slide, forKey: Self.slideKey)
        }
        for (view, x) in zip(parts, seen) {
            slide(view, from: SectionControlsLayout.offset(seenAt: x, restingAt: view.frame.maxX - bounds.width))
        }
        let fade = animation("opacity", from: CGFloat(opacity), to: open ? 1 : 0)
        if open { fade.duration = SectionControlsStyle.fieldFade }
        filterView.layer?.add(fade, forKey: Self.fadeKey)
        // One distance, one curve: the field's leading edge stays with the loupe, and so does the text.
        let from = SectionControlsLayout.travel(glyphSeenAt: glyphSeen)
        let to = SectionControlsLayout.travel(glyphSeenAt: SectionControlsLayout(open: open).glyph.minX)
        filterView.cutText(true)
        for part in filterView.travelling {
            part.layer.add(animation(part.keyPath, from: part.value(from), to: part.value(to)), forKey: Self.slideKey)
        }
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
