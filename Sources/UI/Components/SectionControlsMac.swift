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
        SectionControlsStyle.corners(inTopRightPanelCorner: inTopRightPanelCorner, panelRadius: panelRadius)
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
    final class Field: NSTextField {
        var onEndEditing: () -> Void = {}
        override func textDidEndEditing(_ notification: Notification) {
            super.textDidEndEditing(notification)
            onEndEditing()
        }
    }

    let field = Field()
    let clearButton = NSButton()
    private let icon = NSImageView()
    var inTopRightPanelCorner = false { didSet { needsDisplay = true } }
    var panelRadius: CGFloat = 0 { didSet { needsDisplay = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        icon.image = systemSymbol("magnifyingglass", pointSize: SectionControlsStyle.fieldSymbolSize)
        icon.imageScaling = .scaleNone
        icon.contentTintColor = .controlAccentColor
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: SectionControlsStyle.fieldFontSize)
        field.placeholderString = SectionFilter.label
        field.setAccessibilityLabel(SectionFilter.label)
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        clearButton.isBordered = false
        clearButton.title = ""
        clearButton.imagePosition = .imageOnly
        clearButton.setButtonType(.momentaryChange)
        clearButton.image = systemSymbol("xmark.circle.fill", description: SectionFilter.clearLabel, pointSize: SectionControlsStyle.fieldSymbolSize)
        clearButton.contentTintColor = .secondaryLabelColor
        clearButton.toolTip = SectionFilter.clearLabel
        clearButton.setAccessibilityLabel(SectionFilter.clearLabel)
        clearButton.isHidden = true
        for view in [icon, field, clearButton] as [NSView] { addSubview(view) }
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let side = SectionControlsStyle.fieldIconWidth
        icon.frame = NSRect(x: 0, y: 0, width: side, height: bounds.height)
        clearButton.frame = NSRect(x: bounds.width - side, y: 0, width: side, height: bounds.height)
        let height = ceil(field.intrinsicContentSize.height)
        field.frame = NSRect(x: side, y: ((bounds.height - height) / 2).rounded(.down),
                             width: max(0, bounds.width - side * 2), height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let inset = SectionControlsStyle.fieldBorder / 2
        var corners = SectionControlsStyle.corners(inTopRightPanelCorner: inTopRightPanelCorner, panelRadius: panelRadius)
        corners.topLeft -= inset; corners.topRight -= inset; corners.bottomRight -= inset; corners.bottomLeft -= inset
        let path = SectionControlsStyle.path(in: bounds.insetBy(dx: inset, dy: inset), corners: corners)
        context.addPath(path)
        context.setFillColor(NSColor.controlAccentColor.withAlphaComponent(SectionControlsStyle.fieldFill).cgColor)
        context.fillPath()
        context.addPath(path)
        context.setStrokeColor(NSColor.controlAccentColor.cgColor)
        context.setLineWidth(SectionControlsStyle.fieldBorder)
        context.strokePath()
    }

    /// A click beside the text still lands in it.
    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(field) }
}

/// A section's `[counter] [☰ ⌄] [🔍]`: the filter and sort menu, and the `Filter` field the loupe opens.
/// Right aligned in whatever frame it is given; its width follows the counter and the field.
@MainActor
final class SectionControlsMac: NSView, NSTextFieldDelegate {
    let menuButton = AlbumFilterButtonMac()
    let loupe = SectionLoupeButtonMac()
    let filterView = SectionFilterFieldMac()
    let counterClip = NSView()
    let counterLabel = NSTextField(labelWithString: "")
    private let counterMask = CAGradientLayer()
    private var onText: (String) -> Void = { _ in }
    private var scope: SectionScope?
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
        counterMask.startPoint = CGPoint(x: 0, y: 0.5)
        counterMask.endPoint = CGPoint(x: 1, y: 0.5)
        counterMask.colors = [NSColor.white.cgColor, NSColor.white.cgColor, NSColor.clear.cgColor]
        counterClip.layer?.mask = counterMask
        counterClip.addSubview(counterLabel)
        counterClip.isHidden = true
        filterView.isHidden = true
        filterView.field.delegate = self
        filterView.field.onEndEditing = { [weak self] in self?.editingEnded() }
        filterView.clearButton.target = self
        filterView.clearButton.action = #selector(clearText)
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
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        counterMask.frame = counterClip.bounds
        counterMask.locations = [0, NSNumber(value: Double(counterWidth / clipWidth)), 1]
        CATransaction.commit()
    }

    /// The counter's and the gaps' places take no clicks.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self || hit === counterClip || hit === counterLabel ? nil : hit
    }

    // MARK: What the page says

    func show(_ controls: SectionControls) {
        onText = controls.onText
        if scope != controls.scope { leave(); scope = controls.scope }
        setCounter(controls.counter)
        // A keystroke not delivered yet is newer than the page's text.
        guard delivery == nil else { return }
        if field.stringValue != controls.text { field.stringValue = controls.text }
        filterView.clearButton.isHidden = field.stringValue.isEmpty
        if !field.stringValue.isEmpty { setOpen(true) } else if field.currentEditor() == nil { setOpen(false) }
    }

    /// Another section: nothing typed or counted for the last one stays.
    private func leave() {
        guard scope != nil else { return }
        delivery?.cancel()
        delivery = nil
        field.stringValue = ""
        if field.currentEditor() != nil { window?.makeFirstResponder(nil) }
        setOpen(false)
        counterGeneration &+= 1
        counterText = nil
        clearCounter()
    }

    // MARK: Counter

    /// It slides out from under the menu button, whatever Reduce Motion says, and only fades as it leaves.
    private func setCounter(_ text: String?) {
        guard let text else {
            guard counterText != nil else { return }
            counterText = nil
            counterGeneration &+= 1
            let generation = counterGeneration
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = SectionControlsStyle.counterFade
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
        guard arriving else { return }
        let slide = CABasicAnimation(keyPath: "transform.translation.x")
        slide.fromValue = counterWidth + SectionControlsStyle.counterGap
        slide.toValue = 0
        slide.duration = SectionControlsStyle.counterEntrance
        slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
        counterLabel.layer?.add(slide, forKey: "entrance")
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

    private func setOpen(_ open: Bool) {
        guard open != isOpen else { return }
        isOpen = open
        filterView.isHidden = !open
        loupe.isHidden = open
        resized()
    }

    @objc func openFilter() {
        if field.currentEditor() == nil { previousResponder = window?.firstResponder }
        setOpen(true)
        superview?.layoutSubtreeIfNeeded()
        layoutSubtreeIfNeeded()
        window?.makeFirstResponder(field)
    }

    /// Escape: empties and closes the field, and gives the keyboard back.
    func dismissFilter() {
        delivery?.cancel()
        delivery = nil
        field.stringValue = ""
        filterView.clearButton.isHidden = true
        onText("")
        window?.makeFirstResponder((previousResponder as? NSView)?.window === window ? previousResponder : nil)
        setOpen(false)
    }

    @objc private func clearText() {
        field.stringValue = ""
        filterView.clearButton.isHidden = true
        deliver()
        window?.makeFirstResponder(field)
    }

    private func editingEnded() {
        if field.stringValue.isEmpty { setOpen(false) }
    }

    private func deliver() {
        delivery?.cancel()
        delivery = nil
        onText(field.stringValue)
    }

    func controlTextDidChange(_ notification: Notification) {
        filterView.clearButton.isHidden = field.stringValue.isEmpty
        delivery?.cancel()
        let typed = NSApplication.shared.currentEvent?.type == .keyDown
        guard let delay = PlayerHeaderRules.Search.filterDelay(text: field.stringValue, typed: typed) else { return deliver() }
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.deliver() } }
        delivery = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// The field has the keyboard, so it takes Escape before anything behind it (an album page closing).
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        // Escape reaches a field editor as `complete:`, Command-period as `cancelOperation:`.
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) || commandSelector == #selector(NSResponder.complete(_:)) {
            dismissFilter()
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            deliver()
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
