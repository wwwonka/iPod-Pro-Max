#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import MacTheme
import SwiftCrossUI

extension Sidebar {
    /// Scroll view that keeps its pinned width during sidebar open/close animations so
    /// `NSSplitViewResizingDelegate.carry` cannot stretch it when the pane nears full width.
    final class PinnedScrollView: NSScrollView {
        var allowsFrameWidthMutation = false
        /// Builds the list of another section, for a swipe to show beside this one.
        var makePeek: ((SidebarItem) -> PinnedScrollView?)?
        /// A peek list owns its coordinator (the outline only holds it weakly).
        var peekCoordinator: Sidebar.Coordinator?
        private let sectionSwipe = SidebarSectionSwipe()

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { sectionSwipe.detach() }
        }

        /// The list now shows the section a swipe switched to.
        func sectionDidReload(_ media: SidebarItem) { sectionSwipe.listDidReload(media) }

        /// A peek list sends its scrolling to the sidebar's list, whose swipe moves both.
        weak var scrollOwner: PinnedScrollView?

        // Only layers move. A preview still covers the entire sidebar in AppKit's
        // hit-test coordinates, and the original rows are displaced too.
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard scrollOwner == nil, let hit = super.hitTest(point) else { return nil }
            return sectionSwipe.isPresentingPages ? self : hit
        }

        override func scrollWheel(with event: NSEvent) {
            if let scrollOwner { scrollOwner.scrollWheel(with: event); return }
            if sectionSwipe.handle(event, in: self) { return }
            // The title leaves with the list; the roll, over it, would stay behind.
            if event.scrollingDeltaY != 0 { SectionTitleRollMac.cancel() }
            super.scrollWheel(with: event)
        }

        override func setFrameSize(_ newSize: NSSize) {
            guard allowsFrameWidthMutation || !MacChrome.shared.isAnimatingSidebar else {
                super.setFrameSize(NSSize(width: frame.width, height: newSize.height))
                return
            }
            super.setFrameSize(newSize)
        }
    }

    /// Holds the list, filling it. The sidebar's glass card is drawn behind it by the column.
    final class SlidingContainer: NSView {
        override init(frame: NSRect) {
            super.init(frame: frame)
            // Clip horizontally while letting rows travel into the toolbar above us.
            clipsToBounds = false
            wantsLayer = true
            // The dark glass behind makes the list dark in either appearance.
            appearance = NSAppearance(named: .darkAqua)
        }

        required init?(coder: NSCoder) { fatalError() }

        /// Tells the window chrome which view to slide.
        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            if superview != nil { MainActor.assumeIsolated { MacChrome.shared.sidebarAnchor = self } }
        }

        private var resizeObserver: NSObjectProtocol?

        deinit { if let resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) } }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { MainActor.assumeIsolated { MacChrome.shared.sidebarHierarchyDidChange() } }
            // The list's reach under the toolbar follows the window's size, not only this view's.
            if let resizeObserver = resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) }
            resizeObserver = MainActor.assumeIsolated {
                watchWindowGeometry(of: self) { [weak self] in
                    guard let self else { return }
                    self.resizeSubviews(withOldSize: self.bounds.size)
                }
            }
        }

        override func resizeSubviews(withOldSize oldSize: NSSize) {
            defer { ContentReflectionView.refreshToolbarMask() }
            for dots in subviews where dots is SidebarPageDots {
                dots.setFrameOrigin(NSPoint(x: ((bounds.width - dots.frame.width) / 2).rounded(), y: dots.frame.minY))
            }
            let width = max(bounds.width, MacChrome.shared.pinnedSidebarContentWidth ?? 0)
            guard let scroll = subviews.first else { return }
            let reach = toolbarReach(of: self)
            let mask = (layer?.mask as? CAShapeLayer) ?? CAShapeLayer()
            mask.path = CGPath(rect: CGRect(x: 0, y: isFlipped ? -reach.extend : 0,
                                           width: bounds.width, height: bounds.height + reach.extend), transform: nil)
            layer?.mask = mask
            let target = NSRect(x: 0, y: isFlipped ? -reach.extend : 0, width: width, height: bounds.height + reach.extend)
            if let list = scroll as? NSScrollView, list.contentInsets.top != reach.inset {
                let atTop = list.contentView.bounds.minY <= -list.contentInsets.top + SidebarOutlineStyle.scrollTopTolerance
                list.contentInsets = NSEdgeInsets(top: reach.inset, left: 0, bottom: 0, right: 0)
                list.scrollerInsets = .init() // contentInsets already offsets the scroller below the toolbar.
                if atTop { list.contentView.scroll(to: NSPoint(x: 0, y: -reach.inset)); list.reflectScrolledClipView(list.contentView) }
            }
            if scroll.frame != target {
                let pinned = scroll as? PinnedScrollView
                pinned?.allowsFrameWidthMutation = true
                scroll.frame = target
                pinned?.allowsFrameWidthMutation = false
                scroll.layoutSubtreeIfNeeded()
                if let outline = (scroll as? NSScrollView)?.documentView as? NSOutlineView {
                    outline.sizeLastColumnToFit()
                    outline.tile()
                    outline.layoutSubtreeIfNeeded()
                    outline.enumerateAvailableRowViews { rowView, _ in
                        rowView.needsDisplay = true
                    }
                }
            }
        }
    }

    final class Node: NSObject {
        let title: String
        var icon: String?
        let item: SidebarItem?
        let ejectable: Bool
        let isFolder: Bool
        var children: [Node]
        var subscriptionID: String?
        var sourcePluginID: String?
        var isSyncing: Bool
        var hasError: Bool
        var errorTooltip: String?
        /// The library's own section, at the top: it can't be collapsed, and has a "+" instead.
        var isMain = false

        init(
            title: String,
            icon: String? = nil,
            item: SidebarItem? = nil,
            ejectable: Bool = false,
            isFolder: Bool = false,
            children: [Node] = [],
            subscriptionID: String? = nil,
            sourcePluginID: String? = nil,
            isSyncing: Bool = false,
            hasError: Bool = false,
            errorTooltip: String? = nil
        ) {
            self.title = title
            self.icon = icon
            self.item = item
            self.ejectable = ejectable
            self.isFolder = isFolder
            self.children = children
            self.subscriptionID = subscriptionID
            self.sourcePluginID = sourcePluginID
            self.isSyncing = isSyncing
            self.hasError = hasError
            self.errorTooltip = errorTooltip
        }

        var isGroup: Bool { icon == nil }
    }

    /// An icon the sidebar's vibrancy leaves alone, so its accent color isn't washed out.
    final class FlatImageView: NSImageView {
        override var allowsVibrancy: Bool { false }
    }

    /// Icons in the accent color, white on the selected row, gray when dimmed: what SwiftUI's
    /// sidebar `Label` does.
    private final class PassthroughView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    private final class RenameTextView: NSTextView {
        private let localUndoManager = UndoManager()
        override var undoManager: UndoManager? { localUndoManager }

        override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting stillSelectingFlag: Bool) {
            super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelectingFlag)
            needsDisplay = true
            alignInsertionIndicator()
        }

        override func layout() {
            super.layout()
            alignInsertionIndicator()
        }

        override func updateInsertionPointStateAndRestartTimer(_ restartFlag: Bool) {
            super.updateInsertionPointStateAndRestartTimer(restartFlag)
            alignInsertionIndicator()
        }

        private func alignInsertionIndicator() {
            for subview in subviews where NSStringFromClass(type(of: subview)).contains("InsertionIndicator") {
                var f = subview.frame
                let pad = max(0, (f.width - 2.0) / 2.0)
                if f.minX <= textContainerInset.width + 0.5 {
                    f.origin.x = 0.5 - pad
                } else if f.maxX >= bounds.maxX - textContainerInset.width - 0.5 {
                    f.origin.x = max(0.5 - pad, bounds.maxX - 2.5 - pad)
                }
                if f != subview.frame {
                    subview.frame = f
                }
            }
        }

        override func drawBackground(in rect: NSRect) {
            super.drawBackground(in: rect)
            let sel = selectedRange()
            let len = (string as NSString).length
            guard len > 0, sel.length > 0 else { return }

            NSColor.selectedTextBackgroundColor.setFill()
            if sel.length == len {
                bounds.fill()
                return
            }

            guard let lm = layoutManager, let tc = textContainer else { return }
            let glyphRange = lm.glyphRange(forCharacterRange: sel, actualCharacterRange: nil)
            let origin = textContainerOrigin
            let insetX = textContainerInset.width
            lm.enumerateEnclosingRects(
                forGlyphRange: glyphRange,
                withinSelectedGlyphRange: glyphRange,
                in: tc
            ) { enclosingRect, _ in
                var r = enclosingRect.offsetBy(dx: origin.x, dy: origin.y)
                if r.minX <= origin.x + 0.5 {
                    let delta = r.minX
                    r.origin.x = 0
                    r.size.width += delta
                }
                if r.maxX >= self.bounds.maxX - insetX - 0.5 {
                    r.size.width = self.bounds.maxX - r.minX
                }
                r.fill()
            }
        }
    }

    final class SidebarCell: NSTableCellView, NSTextViewDelegate {
        private var emphasisObservers: [NSObjectProtocol] = []
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            emphasisObservers.forEach(NotificationCenter.default.removeObserver); emphasisObservers.removeAll()
            if let window {
                for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification, MacWindowLifecycle.visualActivationDidChange] {
                    emphasisObservers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                        MainActor.assumeIsolated { self?.updateTextEmphasis() }
                    })
                }
            }
            updateTextEmphasis()
        }
        private func updateTextEmphasis() {
            let opacity: CGFloat = MacWindowLifecycle.shared.isWindowVisuallyActive(window) ? 1 : SidebarOutlineStyle.inactiveTextOpacity
            textField?.alphaValue = opacity; headerLabel?.alphaValue = opacity
        }
        deinit { emphasisObservers.forEach(NotificationCenter.default.removeObserver) }

        var dimmed = false { didSet { updateTint() } }
        var forceBlackIcon = false { didSet { updateTint() } }
        var customIcon: NSImage? { didSet { updateTint() } }
        /// iPod rows only.
        var ejectButton: EjectButton?
        /// Subscribed playlist activity/error indicators.
        var syncSpinner: NSProgressIndicator?
        var errorIndicator: NSImageView?
        /// A section's name: big and white, in a label of its own. The source list restyles the
        /// text field of a group row as a small gray caption, whatever is set on it.
        var headerLabel: NSTextField?
        /// The main section's "+".
        var plusButton: NSButton?
        var keepPlusVisible = false
        var onPlus: () -> Void = {}
        var onRenameCommit: ((String) -> Void)?
        private var preEditTitle = ""
        private var renameBox: NSView?
        private var renameScrollView: NSScrollView?
        private var renameTextView: NSTextView?
        @objc func plusClicked(_ sender: NSButton) { onPlus() }

        func beginInlineEdit() {
            guard let textField, let outline = enclosingOutlineView, renameBox == nil else { return }
            preEditTitle = textField.stringValue
            let font = textField.font ?? NSFont.systemFont(ofSize: NSFont.systemFontSize)

            let box = NSView(frame: .zero)
            box.wantsLayer = true
            box.layer?.cornerRadius = SidebarOutlineStyle.renameCornerRadius
            box.layer?.borderWidth = 0
            box.layer?.backgroundColor = NSColor.keyboardFocusIndicatorColor.withAlphaComponent(0.5).cgColor

            let innerBox = NSView(frame: .zero)
            innerBox.wantsLayer = true
            innerBox.layer?.cornerRadius = 0
            let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            innerBox.layer?.backgroundColor = NSColor.textBackgroundColor.cgColor
            innerBox.autoresizingMask = [.width, .height]

            let borderOverlay = PassthroughView(frame: .zero)
            borderOverlay.wantsLayer = true
            borderOverlay.layer?.cornerRadius = 0
            borderOverlay.layer?.borderWidth = 1.0 / max(1.0, outline.window?.backingScaleFactor ?? 2.0)
            borderOverlay.layer?.borderColor = (dark ? NSColor.white.withAlphaComponent(0.22) : NSColor.black.withAlphaComponent(0.15)).cgColor
            borderOverlay.layer?.backgroundColor = NSColor.clear.cgColor
            borderOverlay.autoresizingMask = [.width, .height]

            let scroll = NSScrollView(frame: .zero)
            scroll.drawsBackground = false
            scroll.borderType = .noBorder
            scroll.hasVerticalScroller = false
            scroll.hasHorizontalScroller = false
            scroll.autohidesScrollers = true
            scroll.scrollerStyle = .overlay
            scroll.verticalScroller?.controlSize = .small
            scroll.autoresizingMask = [.width, .height]

            let textView = RenameTextView(frame: .zero)
            textView.string = preEditTitle
            textView.font = font
            textView.drawsBackground = false
            textView.textColor = .labelColor
            textView.insertionPointColor = .controlAccentColor
            textView.selectedTextAttributes = [
                .backgroundColor: NSColor.clear,
                .foregroundColor: NSColor.labelColor,
            ]
            textView.isRichText = false
            textView.importsGraphics = false
            textView.allowsUndo = true
            textView.isEditable = true
            textView.isSelectable = true
            textView.isVerticallyResizable = true
            textView.isHorizontallyResizable = false
            textView.textContainerInset = NSSize(width: SidebarOutlineStyle.renameTextInset, height: 0)
            textView.textContainer?.lineFragmentPadding = 0
            textView.textContainer?.widthTracksTextView = false
            textView.delegate = self

            scroll.documentView = textView
            innerBox.addSubview(scroll)
            innerBox.addSubview(borderOverlay, positioned: .below, relativeTo: scroll)
            box.addSubview(innerBox)

            renameBox = box
            renameScrollView = scroll
            renameTextView = textView

            textField.isHidden = true
            outline.addSubview(box, positioned: .above, relativeTo: nil)
            resizeRenameBox(scrollToSelection: false)
            outline.window?.makeKey()
            outline.window?.makeFirstResponder(textView)
            textView.selectAll(nil)
            textView.scroll(.zero)
        }

        private func resizeRenameBox(scrollToSelection: Bool = true) {
            guard let box = renameBox,
                  let scroll = renameScrollView,
                  let textView = renameTextView,
                  let textField,
                  let outline = enclosingOutlineView,
                  let layoutManager = textView.layoutManager,
                  let textContainer = textView.textContainer else { return }

            let labelTitleRect = textField.cell?.titleRect(forBounds: textField.bounds) ?? textField.bounds
            let labelTextInOutline = outline.convert(textField.convert(labelTitleRect, to: self), from: self)
            let maxScrollWidth = max(44, outline.bounds.maxX - labelTextInOutline.minX - 20)

            textContainer.containerSize = NSSize(width: max(10, maxScrollWidth - 4), height: .greatestFiniteMagnitude)
            layoutManager.ensureLayout(for: textContainer)
            let glyphCount = layoutManager.numberOfGlyphs
            let used = glyphCount > 0
                ? layoutManager.boundingRect(forGlyphRange: NSRange(location: 0, length: glyphCount), in: textContainer)
                : .zero
            let font = textView.font ?? NSFont.systemFont(ofSize: NSFont.systemFontSize)
            let lineHeight = ceil(layoutManager.defaultLineHeight(for: font))
            let maxScrollHeight = lineHeight * 3

            let scrollW = min(maxScrollWidth, max(6, ceil(used.width) + 4))
            let contentH = max(lineHeight, ceil(used.height))
            let scrollH = min(maxScrollHeight, contentH)
            scroll.hasVerticalScroller = contentH > maxScrollHeight
            scroll.scrollerStyle = .overlay
            scroll.verticalScroller?.controlSize = .mini

            let originX = labelTextInOutline.minX - 3
            let originY = labelTextInOutline.minY - 3
            box.frame = NSRect(x: originX, y: originY, width: scrollW + 6, height: scrollH + 6)
            if let inner = box.subviews.first {
                inner.frame = box.bounds.insetBy(dx: SidebarOutlineStyle.renameBoxPadding, dy: SidebarOutlineStyle.renameBoxPadding)
                scroll.frame = inner.bounds
                inner.subviews.last?.frame = inner.bounds
            }
            textView.frame = NSRect(x: 0, y: 0, width: scroll.contentSize.width, height: max(scrollH, contentH))
            if scrollToSelection {
                textView.scrollRangeToVisible(textView.selectedRange())
            }
        }

        func textDidChange(_ notification: Notification) {
            resizeRenameBox()
        }

        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                let outline = enclosingOutlineView
                finishInlineEdit(commit: true)
                if let outline { outline.window?.makeFirstResponder(outline) }
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                let outline = enclosingOutlineView
                finishInlineEdit(commit: false)
                if let outline { outline.window?.makeFirstResponder(outline) }
                return true
            }
            return false
        }

        private var enclosingOutlineView: NSOutlineView? {
            var v: NSView? = superview
            while let current = v {
                if let outline = current as? NSOutlineView { return outline }
                v = current.superview
            }
            return nil
        }

        func textDidEndEditing(_ notification: Notification) {
            finishInlineEdit(commit: true)
        }

        var isEditingInline: Bool { renameBox != nil }

        func ensureSyncIndicators() {
            if syncSpinner == nil {
                let spinner = NSProgressIndicator()
                spinner.style = .spinning
                spinner.controlSize = .small
                spinner.isDisplayedWhenStopped = false
                spinner.isHidden = true
                spinner.translatesAutoresizingMaskIntoConstraints = false
                addSubview(spinner)
                NSLayoutConstraint.activate([
                    spinner.widthAnchor.constraint(equalToConstant: SidebarOutlineStyle.syncIndicatorSize),
                    spinner.heightAnchor.constraint(equalToConstant: SidebarOutlineStyle.syncIndicatorSize),
                    spinner.centerYAnchor.constraint(equalTo: centerYAnchor),
                    spinner.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
                ])
                syncSpinner = spinner
            }
            if errorIndicator == nil {
                let img = NSImageView()
                // Grey like the sidebar's other symbols: one tint, no yellow multicolor fill.
                var warning = systemSymbol("exclamationmark.triangle.fill", description: SidebarEditing.loadFailed, pointSize: SidebarOutlineStyle.syncWarningGlyphSize)
                if #available(macOS 13, *) { warning = warning?.withSymbolConfiguration(.preferringMonochrome()) }
                warning?.isTemplate = true
                img.image = warning
                img.contentTintColor = .secondaryLabelColor
                img.isHidden = true
                img.translatesAutoresizingMaskIntoConstraints = false
                addSubview(img)
                NSLayoutConstraint.activate([
                    img.widthAnchor.constraint(equalToConstant: SidebarOutlineStyle.syncIndicatorSize),
                    img.heightAnchor.constraint(equalToConstant: SidebarOutlineStyle.syncIndicatorSize),
                    img.centerYAnchor.constraint(equalTo: centerYAnchor),
                    img.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
                ])
                errorIndicator = img
            }
        }

        func finishInlineEdit(commit: Bool) {
            guard let box = renameBox, let textView = renameTextView, let textField else { return }
            let edited = textView.string
            renameBox = nil
            renameScrollView = nil
            renameTextView = nil
            box.removeFromSuperview()
            textField.isHidden = false
            if let trimmed = SidebarEditing.renamedTitle(edited, committing: commit) {
                textField.stringValue = trimmed
                onRenameCommit?(trimmed)
            } else {
                textField.stringValue = preEditTitle
            }
        }

        // The "+" shows while the pointer is on the section's header, fading in and out.
        private var headerTracking: NSTrackingArea?
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let headerTracking { removeTrackingArea(headerTracking) }
            guard plusButton != nil else { return }
            let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
            addTrackingArea(area)
            headerTracking = area
        }
        override func mouseEntered(with event: NSEvent) {
            guard !MacChrome.shared.isAnimatingSidebar else { return }
            fadePlus(to: 1)
        }
        override func mouseExited(with event: NSEvent) {
            guard !keepPlusVisible else { return }
            fadePlus(to: 0)
        }
        func fadePlus(to alpha: CGFloat, duration: TimeInterval? = nil) {
            guard let plus = plusButton, !plus.isHidden else { return }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = duration ?? (alpha == 0 ? SidebarOutlineStyle.addButtonFadeOut : SidebarOutlineStyle.addButtonFadeIn)
                context.timingFunction = CAMediaTimingFunction(name: alpha == 0 ? .easeIn : .easeOut)
                plus.animator().alphaValue = alpha
            }
        }
        /// A reused cell starts without the "+".
        func resetPlus() { plusButton?.alphaValue = 0 }

        override var backgroundStyle: NSView.BackgroundStyle {
            didSet {
                updateTint()
                ejectButton?.onAccent = backgroundStyle == .emphasized
            }
        }

        func updateTint() {
            let color: NSColor =
                forceBlackIcon ? .black
                : dimmed ? .secondaryLabelColor
                : backgroundStyle == .emphasized ? .alternateSelectedControlTextColor
                : .controlAccentColor
            imageView?.contentTintColor = color
            if let customIcon {
                imageView?.image = Self.colored(customIcon, color: color)
                return
            }
            // The source list overrides a template image's tint with its own gray, so the symbol
            // carries its color itself (a palette configuration the list can't restyle).
            if #available(macOS 12, *), let image = imageView?.image,
               let tinted = image.withSymbolConfiguration(.init(paletteColors: [color])) {
                imageView?.image = tinted
            }
        }

        private static func colored(_ source: NSImage, color: NSColor) -> NSImage {
            let result = NSImage(size: source.size, flipped: false) { rect in
                source.draw(in: rect)
                color.setFill()
                rect.fill(using: .sourceIn)
                return true
            }
            result.accessibilityDescription = source.accessibilityDescription
            result.alignmentRect = source.alignmentRect
            return result
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            updateTint()
        }
    }
}
#endif
