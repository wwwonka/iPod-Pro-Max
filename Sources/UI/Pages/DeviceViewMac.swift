#if canImport(AppKitBackend)
    import AppKit
    import AppKitBackend
    import SwiftCrossUI
    import iPodKit

    /// Inline rename actions with the same native hover language as the rail: quiet outline at
    /// rest, then a white filled symbol under the pointer. AppKit tracking avoids view rebuilds.
    struct MacRenameControls: NSViewRepresentable {
        var editing: Bool
        var onEdit: () -> Void
        var onConfirm: () -> Void
        var onCancel: () -> Void

        func makeCoordinator() -> Coordinator { Coordinator() }
        func makeNSView(context: Context) -> RenameControlsView {
            let view = RenameControlsView()
            view.coordinator = context.coordinator
            return view
        }
        func updateNSView(_ view: RenameControlsView, context: Context) {
            context.coordinator.onEdit = onEdit
            context.coordinator.onConfirm = onConfirm
            context.coordinator.onCancel = onCancel
            view.setEditing(editing)
        }
        func sizeThatFits(_ proposal: ProposedViewSize, nsView: RenameControlsView, context: Context) -> ViewSize {
            ViewSize(editing ? 56 : 24, 34)
        }

        final class Coordinator {
            var onEdit: () -> Void = {}
            var onConfirm: () -> Void = {}
            var onCancel: () -> Void = {}
        }
    }

    final class RenameControlsView: NSView {
        static let actionWidth: CGFloat = 20
        static let actionStep: CGFloat = 20
        static let textActionGap: CGFloat = 6
        var coordinator: MacRenameControls.Coordinator?
        private lazy var edit = makeButton(outline: "pencil", filled: "pencil", label: "Rename", action: #selector(editName(_:)))
        private lazy var confirm = makeButton(outline: "checkmark.circle", filled: "checkmark.circle.fill", label: "Confirm rename", action: #selector(confirmName(_:)))
        private lazy var cancel = makeButton(outline: "xmark.circle", filled: "xmark.circle.fill", label: "Cancel rename", action: #selector(cancelName(_:)))
        private var currentEditing: Bool?
        private var transitionRevision = 0
        private var editLeading: CGFloat = 0
        private var editingLeading: CGFloat = 0

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            addSubview(edit); addSubview(confirm); addSubview(cancel)
            setEditing(false)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func hitTest(_ point: NSPoint) -> NSView? {
            let hit = super.hitTest(point)
            return hit === self ? nil : hit
        }
        func placeActions(at leading: CGFloat, editing: Bool) {
            if editing { editingLeading = leading } else { editLeading = leading }
            needsLayout = true
            layoutSubtreeIfNeeded()
        }
        func setEditing(_ editing: Bool) {
            guard currentEditing != editing else { return }
            let initial = currentEditing == nil
            currentEditing = editing
            transitionRevision += 1
            let revision = transitionRevision
            edit.isEnabled = !editing; confirm.isEnabled = editing; cancel.isEnabled = editing
            let incoming = editing ? [confirm, cancel] : [edit]
            let outgoing = editing ? [edit] : [confirm, cancel]
            for button in incoming {
                if !initial { button.prepareForAppearance() }
                button.isHidden = false
                if initial { button.alphaValue = 1 } else { button.playAppear() }
            }
            for button in outgoing {
                if initial { button.alphaValue = 0; button.isHidden = true }
                else {
                    button.playDisappear { [weak self, weak button] in
                        guard self?.transitionRevision == revision else { return }
                        button?.isHidden = true
                    }
                }
            }
        }
        override func layout() {
            super.layout()
            // Slightly below the title's ink center, per the optical review.
            let y = (bounds.height - 24) / 2 + 0.5
            edit.frame = NSRect(x: editLeading, y: y, width: Self.actionWidth, height: 24)
            confirm.frame = NSRect(x: editingLeading, y: y, width: Self.actionWidth, height: 24)
            cancel.frame = NSRect(x: editingLeading + Self.actionStep, y: y, width: Self.actionWidth, height: 24)
        }
        private func makeButton(outline: String, filled: String, label: String, action: Selector) -> HoverSymbolButton {
            let button = HoverSymbolButton(outline: outline, filled: filled)
            button.target = self; button.action = action
            button.setButtonType(.momentaryChange)
            button.toolTip = label; button.setAccessibilityLabel(label)
            return button
        }
        @objc private func editName(_ sender: Any?) { coordinator?.onEdit() }
        @objc private func confirmName(_ sender: Any?) { coordinator?.onConfirm() }
        @objc private func cancelName(_ sender: Any?) { coordinator?.onCancel() }
    }

    /// One native text control for both display and editing. Switching modes therefore cannot
    /// change the glyph origin, baseline or height; only editability and first responder change.
    struct MacInlineNameEditor: NSViewRepresentable {
        @Binding var text: String
        var displayText: String
        var textWidth: Int
        var editing: Bool
        var onEdit: () -> Void
        var onSubmit: (String) -> Void
        var onCancel: () -> Void
        var inputRules: DeviceNameInputRules = .general

        func makeCoordinator() -> Coordinator { Coordinator() }
        func makeNSView(context: Context) -> InlineNameEditorView { context.coordinator.makeView() }
        func updateNSView(_ view: InlineNameEditorView, context: Context) {
            context.coordinator.update(view, text: text, displayText: displayText, textWidth: textWidth,
                editing: editing, setText: { text = $0 }, onEdit: onEdit, onSubmit: onSubmit, onCancel: onCancel, inputRules: inputRules)
        }
        func sizeThatFits(_ proposal: ProposedViewSize, nsView: InlineNameEditorView, context: Context) -> ViewSize {
            ViewSize(min(Double(max(320, textWidth) + 59), proposal.width ?? .infinity), 34)
        }

        final class Coordinator: NSObject, NSTextFieldDelegate {
            weak var field: NSTextField?
            private weak var view: InlineNameEditorView?
            private let formatter = DeviceNameFormatter()
            private var originalName = ""
            private var outsideClickMonitor: Any?
            var editing = false
            let controls = MacRenameControls.Coordinator()
            var setText: (String) -> Void = { _ in }
            var onSubmit: (String) -> Void = { _ in }
            var onCancel: () -> Void = {}

            deinit { if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) } }

            private func watchOutsideClicks() {
                stopWatchingOutsideClicks()
                outsideClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                    MainActor.assumeIsolated { self?.cancelIfOutside(event) }
                    return event
                }
            }
            private func stopWatchingOutsideClicks() {
                if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
                outsideClickMonitor = nil
            }
            func cancelIfOutside(_ event: NSEvent) {
                guard editing, let view else { return }
                if event.window === view.window {
                    let point = view.convert(event.locationInWindow, from: nil)
                    if view.bounds.contains(point) { return }
                }
                cancel()
            }

            func makeView() -> InlineNameEditorView {
                let view = InlineNameEditorView()
                field = view.field
                self.view = view
                view.field.formatter = formatter
                view.field.delegate = self
                view.field.target = self
                view.field.action = #selector(submit)
                view.field.cell?.sendsActionOnEndEditing = false
                view.controls.coordinator = controls
                return view
            }

            func update(_ view: InlineNameEditorView, text: String, displayText: String, textWidth: Int,
                        editing: Bool, setText: @escaping (String) -> Void, onEdit: @escaping () -> Void,
                        onSubmit: @escaping (String) -> Void, onCancel: @escaping () -> Void,
                        inputRules: DeviceNameInputRules = .general) {
                self.setText = setText; self.onSubmit = onSubmit; self.onCancel = onCancel
                controls.onEdit = onEdit
                controls.onConfirm = { [weak self] in self?.submit() }
                controls.onCancel = { [weak self] in self?.cancel() }
                formatter.rules = inputRules
                if editing && !self.editing { originalName = displayText }
                let field = view.field
                let wanted = editing ? text : displayText
                // AppKit owns the live draft, selection and horizontal scroll. A delayed body
                // update must not put an older binding value back into the active field editor.
                if !editing || !self.editing {
                    if field.stringValue != wanted { field.stringValue = wanted }
                }
                view.update(textWidth: CGFloat(textWidth), editing: editing)
                if field.isEditable != editing { field.isEditable = editing }
                if field.isSelectable != editing { field.isSelectable = editing }
                if editing != self.editing {
                    self.editing = editing
                    if editing {
                        watchOutsideClicks()
                        DispatchQueue.main.async { [weak self, weak field] in
                            guard self?.editing == true, let field, let window = field.window else { return }
                            window.makeFirstResponder(field)
                            field.currentEditor()?.selectedRange = NSRange(location: 0, length: field.stringValue.utf16.count)
                            NSCursor.arrow.set()
                            if let editor = field.currentEditor() { window.invalidateCursorRects(for: editor) }
                        }
                    } else {
                        stopWatchingOutsideClicks()
                        if field.currentEditor() != nil { field.window?.makeFirstResponder(nil) }
                    }
                }
            }

            func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
                if commandSelector == #selector(NSResponder.cancelOperation(_:)) { cancel(); return true }
                if commandSelector == #selector(NSResponder.insertNewline(_:)) { submit(); return true }
                return false
            }

            func controlTextDidChange(_ notification: Notification) { view?.positionActions() }
            private func cancel() {
                guard editing, let field else { return }
                editing = false
                stopWatchingOutsideClicks()
                field.window?.makeFirstResponder(nil)
                field.stringValue = originalName
                field.isEditable = false; field.isSelectable = false
                view?.update(textWidth: CGFloat((originalName as NSString).size(withAttributes: [.font: field.font!]).width), editing: false)
                onCancel()
            }
            // Publish once on submit; live typing only positions the native actions.
            @objc func submit() {
                guard editing, let field else { return }
                let value = field.currentEditor()?.string ?? field.stringValue
                if value.trimmingCharacters(in: .whitespaces) == originalName { cancel(); return }
                setText(value)
                onSubmit(value)
            }
        }
    }

    final class InlineNameEditorView: NSView {
        let field = NameTextField(frame: .zero)
        let controls = RenameControlsView(frame: .zero)
        private var textWidth: CGFloat = 320
        private var editing = false

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            field.cell = NameTextFieldCell(textCell: "")
            field.font = .systemFont(ofSize: 26, weight: .bold)
            field.isBordered = false; field.drawsBackground = false
            field.focusRingType = .none; field.lineBreakMode = .byClipping
            field.alignment = .left; field.maximumNumberOfLines = 1
            field.cell?.wraps = false; field.cell?.isScrollable = true
            addSubview(field)
            addSubview(controls, positioned: .above, relativeTo: field)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
        func update(textWidth: CGFloat, editing: Bool) {
            let width = max(320, textWidth)
            let resized = self.textWidth != width
            self.textWidth = width; self.editing = editing
            positionActions()
            controls.setEditing(editing)
            if resized { needsLayout = true }
        }
        func positionActions() {
            let text = field.currentEditor()?.string ?? field.stringValue
            let measured = (text as NSString).size(withAttributes: [.font: field.font!]).width
            let limit = max(0, min(textWidth, bounds.width - 59))
            controls.placeActions(at: min(limit, max(12, ceil(measured) + RenameControlsView.textActionGap)), editing: editing)
        }
        override func layout() {
            super.layout()
            let rect = NSRect(x: 0, y: 0, width: max(0, min(textWidth, bounds.width - 59)), height: bounds.height)
            if field.frame != rect { field.frame = rect }
            if controls.frame != bounds { controls.frame = bounds }
            positionActions()
        }
    }

    final class HoverSymbolButton: NSButton {
        private let outline: String
        private let filled: String
        private var tracking: NSTrackingArea?
        private(set) var hovered = false
        private var waitsForMovement = false
        private let glyphView = NSImageView()

        init(outline: String, filled: String) {
            self.outline = outline; self.filled = filled
            super.init(frame: .zero)
            isBordered = false; imagePosition = .imageOnly; focusRingType = .none
            glyphView.wantsLayer = true
            addSubview(glyphView)
            refresh(animated: false)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func layout() { super.layout(); glyphView.frame = bounds }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
        override func cursorUpdate(with event: NSEvent) { NSCursor.arrow.set() }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); window?.acceptsMouseMovedEvents = true }
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard isEnabled, alphaValue > 0.01, super.hitTest(point) != nil else { return nil }
            return self
        }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let next = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeInActiveApp], owner: self)
            addTrackingArea(next); tracking = next
        }
        override func mouseEntered(with event: NSEvent) {
            guard !waitsForMovement, isEnabled else { return }
            setHovered(true)
        }
        override func mouseMoved(with event: NSEvent) {
            guard isEnabled else { return }
            waitsForMovement = false
            setHovered(true)
        }
        override func mouseExited(with event: NSEvent) { setHovered(false) }
        private func setHovered(_ value: Bool) {
            guard hovered != value else { return }
            hovered = value
            refresh(animated: true)
        }
        func prepareForAppearance() {
            waitsForMovement = true
            hovered = false
            refresh(animated: false)
        }
        func playAppear() { fade(to: 1, completion: {}) }
        func playDisappear(completion: @escaping () -> Void) { fade(to: 0, completion: completion) }
        private func fade(to alpha: CGFloat, completion: @escaping () -> Void) {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : alpha > 0 ? SymbolInteraction.hoverFadeIn : SymbolInteraction.hoverFadeOut
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                animator().alphaValue = alpha
            }, completionHandler: completion)
        }
        private func refresh(animated: Bool) {
            if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                let fade = CATransition(); fade.type = .fade
                fade.duration = hovered ? SymbolInteraction.hoverFadeIn : SymbolInteraction.hoverFadeOut
                fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                glyphView.layer?.add(fade, forKey: "symbolHover")
            } else { glyphView.layer?.removeAnimation(forKey: "symbolHover") }
            if #available(macOS 11.0, *) {
                glyphView.image = NSImage(systemSymbolName: hovered ? filled : outline, accessibilityDescription: nil)
                glyphView.symbolConfiguration = .init(pointSize: 15, weight: .regular)
            }
            let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            glyphView.contentTintColor = hovered ? (dark ? .white : .black) : .secondaryLabelColor
        }
    }

    /// Stable native storage drawing: resizing redraws one view instead of rebuilding a GeometryReader tree.
    final class StorageBarView: NSView, ContentReflectionDrawable {
        private var total: Int64
        private var values: [Int64]
        var contentReflectionRevision: Int {
            var hash = Hasher(); hash.combine(total); hash.combine(values); return hash.finalize()
        }
        private var colors: [NSColor] = [.systemBlue, .systemPurple, .systemOrange, .systemPink,
                                         .systemGreen, .systemGray]

        init(total: Int64, values: [Int64]) {
            self.total = total
            self.values = values
            super.init(frame: .zero)
            wantsLayer = true
            layer?.cornerRadius = 6
            layer?.masksToBounds = true
        }
        required init?(coder: NSCoder) { fatalError() }
        func update(total: Int64, values: [Int64], colors: [NSColor]) {
            guard self.total != total || self.values != values || self.colors != colors else { return }
            self.total = total; self.values = values; self.colors = colors; needsDisplay = true
        }
        override var isFlipped: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            NSColor.secondaryLabelColor.withAlphaComponent(0.12).setFill()
            bounds.fill()
            guard total > 0 else { return }
            var x: CGFloat = 0
            for (index, value) in values.enumerated() where value > 0 {
                // A real but proportionally tiny category must still be identifiable. Three points
                // is enough to expose its color without materially falsifying the capacity scale.
                let proportional = bounds.width * CGFloat(Double(value) / Double(total))
                let width = min(bounds.width - x, max(3, proportional))
                guard width > 0 else { continue }
                colors[min(index, colors.count - 1)].setFill()
                NSRect(x: x, y: 0, width: width, height: bounds.height).fill()
                x += width
            }
        }
    }

#endif

#if canImport(AppKitBackend)
    /// The iPod page's tabs, in the strip under the toolbar: centred on the window itself (not on the
    /// page beside the rail), and each as wide as its bold title so selecting one moves nothing.
    struct DeviceTabStrip: NSViewRepresentable {
        var titles: [String]
        var selected: Int
        var onSelect: (Int) -> Void

        func makeNSView(context: Context) -> Strip { Strip() }
        func updateNSView(_ strip: Strip, context: Context) {
            strip.onSelect = onSelect
            strip.show(titles, selected: selected)
        }
        func sizeThatFits(_ proposal: ProposedViewSize, nsView: Strip, context: Context) -> ViewSize {
            ViewSize(proposal.width ?? 400, Double(DeviceView.tabStrip))
        }

        final class Strip: NSView {
            var onSelect: (Int) -> Void = { _ in }
            private var buttons: [NSButton] = []
            private var widths: [CGFloat] = []
            private var selected = -1
            private static let gap: CGFloat = 8
            private static let inset: CGFloat = 10

            override var isFlipped: Bool { true }
            /// Only the titles take clicks; the page scrolling under the strip keeps the rest.
            override func hitTest(_ point: NSPoint) -> NSView? {
                let hit = super.hitTest(point)
                return hit === self ? nil : hit
            }

            func show(_ titles: [String], selected: Int) {
                if buttons.map(\.title) != titles {
                    buttons.forEach { $0.removeFromSuperview() }
                    buttons = titles.enumerated().map { index, title in
                        let button = NSButton(title: title, target: self, action: #selector(pick(_:)))
                        button.isBordered = false
                        button.tag = index
                        button.setButtonType(.momentaryChange)
                        addSubview(button)
                        return button
                    }
                    let bold = NSFont.systemFont(ofSize: 13, weight: .bold)
                    widths = titles.map { ceil(($0 as NSString).size(withAttributes: [.font: bold]).width) + Self.inset * 2 }
                    self.selected = -1
                }
                guard selected != self.selected else { return }
                self.selected = selected
                for (index, button) in buttons.enumerated() {
                    let on = index == selected
                    let style = NSMutableParagraphStyle(); style.alignment = .center
                    button.attributedTitle = NSAttributedString(string: button.title, attributes: [
                        .font: NSFont.systemFont(ofSize: 13, weight: on ? .bold : .regular),
                        .foregroundColor: on ? NSColor.controlAccentColor : NSColor.secondaryLabelColor,
                        .paragraphStyle: style,
                    ])
                    button.setAccessibilityValue(on ? "selected" : nil)
                }
                needsLayout = true
            }

            @objc private func pick(_ sender: NSButton) { onSelect(sender.tag) }

            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                needsLayout = true
            }

            override func layout() {
                super.layout()
                guard !buttons.isEmpty else { return }
                // The window's middle, in this strip's coordinates.
                let windowMid = window?.contentView.map { convert(NSPoint(x: $0.bounds.midX, y: 0), from: $0).x } ?? bounds.midX
                let total = widths.reduce(0, +) + Self.gap * CGFloat(widths.count - 1)
                var x = (windowMid - total / 2).rounded()
                for (button, width) in zip(buttons, widths) {
                    let height = button.intrinsicContentSize.height
                    button.frame = NSRect(x: x, y: ((bounds.height - height) / 2).rounded(), width: width, height: height)
                    x += width + Self.gap
                }
            }
        }
    }
#endif

#if canImport(AppKitBackend)
    /// The Photos tab: the iPod's own thumbnails, in a grid. Read and decoded off the main thread,
    /// drawn as layers (no view per photo).
    struct DevicePhotoGrid: NSViewRepresentable {
        var device: IPodDevice
        var revision: Int

        func makeNSView(context: Context) -> NSScrollView {
            let scroll = NSScrollView()
            scroll.drawsBackground = false
            scroll.hasVerticalScroller = true
            // Clear of the panel's rounded bottom corner.
            scroll.scrollerInsets = NSEdgeInsets(top: 0, left: 0, bottom: CGFloat(floatingPanelRadius), right: 0)
            scroll.autohidesScrollers = true
            scroll.documentView = Grid()
            return scroll
        }
        func updateNSView(_ scroll: NSScrollView, context: Context) {
            (scroll.documentView as? Grid)?.load(device: device, key: device.id + "-\(revision)")
        }
        func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> ViewSize {
            ViewSize(proposal.width ?? 600, proposal.height ?? 400)
        }

        final class Grid: NSView {
            private var key = ""
            private var images: [CGImage] = []
            private var tiles: [CALayer] = []
            private let caption = NSTextField(labelWithString: "Reading the iPod…")
            private static let gap: CGFloat = 10
            private static let inset: CGFloat = 24

            override var isFlipped: Bool { true }
            override init(frame: NSRect) {
                super.init(frame: frame)
                wantsLayer = true
                caption.font = .systemFont(ofSize: 11)
                caption.textColor = .secondaryLabelColor
                addSubview(caption)
            }
            required init?(coder: NSCoder) { fatalError() }

            func load(device: IPodDevice, key: String) {
                guard key != self.key else { return }
                self.key = key
                let mount = device.mountPoint, generation = device.generation
                Task { [weak self] in
                    let images = await Task.detached(priority: .userInitiated) { () -> [CGImage] in
                        IPodPhotoThumbnails.read(mountPoint: mount, generation: generation).compactMap(Self.image)
                    }.value
                    guard let self, self.key == key else { return }
                    self.show(images)
                }
            }

            private static func image(_ thumb: IPodPhotoThumbnails.Thumbnail) -> CGImage? {
                guard let provider = CGDataProvider(data: Data(thumb.rgba) as CFData) else { return nil }
                return CGImage(width: thumb.width, height: thumb.height, bitsPerComponent: 8, bitsPerPixel: 32,
                               bytesPerRow: thumb.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
            }

            private func show(_ images: [CGImage]) {
                self.images = images
                tiles.forEach { $0.removeFromSuperlayer() }
                tiles = images.map { image in
                    let tile = CALayer()
                    tile.contents = image
                    tile.contentsGravity = .resizeAspectFill
                    tile.masksToBounds = true
                    tile.cornerRadius = 4
                    if #available(macOS 10.15, *) { tile.cornerCurve = .continuous }
                    layer?.addSublayer(tile)
                    return tile
                }
                caption.stringValue = images.isEmpty ? "No photos on this iPod" : DeviceView.Tab.photos.count(images.count)
                needsLayout = true
                relayout()
                scroll(NSPoint(x: 0, y: 0))
            }

            override func viewDidMoveToSuperview() {
                super.viewDidMoveToSuperview()
                superview?.postsFrameChangedNotifications = true
                NotificationCenter.default.addObserver(self, selector: #selector(clipResized), name: NSView.frameDidChangeNotification, object: superview)
            }
            deinit { NotificationCenter.default.removeObserver(self) }
            @objc private func clipResized() { relayout() }

            private func relayout() {
                guard let clip = superview else { return }
                let width = clip.bounds.width
                caption.sizeToFit()
                caption.frame.origin = NSPoint(x: Self.inset, y: 0)
                let aspect: CGFloat = images.first.map { CGFloat($0.height) / CGFloat($0.width) } ?? 0.68
                let available = max(1, width - Self.inset * 2)
                let columns = max(1, Int((available + Self.gap) / (150 + Self.gap)))
                let side = floor((available - Self.gap * CGFloat(columns - 1)) / CGFloat(columns))
                let tileHeight = (side * aspect).rounded()
                let top = caption.frame.maxY + 8
                CATransaction.begin(); CATransaction.setDisableActions(true)
                for (index, tile) in tiles.enumerated() {
                    let row = index / columns, column = index % columns
                    tile.frame = CGRect(x: Self.inset + CGFloat(column) * (side + Self.gap),
                                        y: top + CGFloat(row) * (tileHeight + Self.gap), width: side, height: tileHeight)
                }
                CATransaction.commit()
                let rows = (tiles.count + columns - 1) / columns
                let height = max(clip.bounds.height, top + CGFloat(rows) * (tileHeight + Self.gap) + Self.inset)
                if frame.size != NSSize(width: width, height: height) { setFrameSize(NSSize(width: width, height: height)) }
            }
        }
    }
#endif
