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
        var coordinator: MacRenameControls.Coordinator?
        private lazy var edit = makeButton(outline: "pencil", filled: "pencil",
                                           label: "Rename", action: #selector(editName(_:)))
        private lazy var confirm = makeButton(outline: "checkmark.circle", filled: "checkmark.circle.fill",
                                              label: "Confirm rename", action: #selector(confirmName(_:)))
        private lazy var cancel = makeButton(outline: "xmark.circle", filled: "xmark.circle.fill",
                                             label: "Cancel rename", action: #selector(cancelName(_:)))
        private var currentEditing: Bool?
        private var transitionRevision = 0
        /// The top of the name's lowercase letters (its x-height), from this view's top.
        var xHeightTop: CGFloat? { didSet { if xHeightTop != oldValue { needsLayout = true } } }

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            addSubview(edit); addSubview(confirm); addSubview(cancel)
            setEditing(false)
        }
        required init?(coder: NSCoder) { fatalError() }
        func setEditing(_ editing: Bool) {
            guard currentEditing != editing else { return }
            let initial = currentEditing == nil
            currentEditing = editing
            transitionRevision += 1
            let revision = transitionRevision
            if initial {
                edit.isHidden = editing
                confirm.isHidden = !editing
                cancel.isHidden = !editing
            } else if editing {
                edit.playDisappear { [weak self] in
                    guard let self, self.transitionRevision == revision else { return }
                    self.edit.isHidden = true
                    self.confirm.isHidden = false; self.cancel.isHidden = false
                    self.confirm.playAppear(); self.cancel.playAppear()
                }
            } else {
                confirm.playDisappear { [weak self] in
                    guard let self, self.transitionRevision == revision else { return }
                    self.confirm.isHidden = true; self.cancel.isHidden = true
                    self.edit.isHidden = false; self.edit.playAppear()
                }
            }
            needsLayout = true
        }
        override func layout() {
            super.layout()
            // The pencil glyph is optically top-heavy inside NSButton; lower it slightly so its
            // visual centre matches the 26-point title rather than its bounding box.
            // The pencil's top lines up with the top of the name's lowercase letters.
            if let xHeightTop, #available(macOS 11, *),
               let glyph = NSImage(systemSymbolName: "pencil", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 15, weight: .regular)) {
                let boxTop = xHeightTop - (24 - glyph.size.height) / 2
                edit.frame = NSRect(x: 0, y: (bounds.height - boxTop - 24).rounded(), width: 24, height: 24)
            } else {
                edit.frame = NSRect(x: 0, y: 2, width: 24, height: 24)
            }
            confirm.frame = NSRect(x: 0, y: (bounds.height - 24) / 2, width: 24, height: 24)
            cancel.frame = NSRect(x: 32, y: confirm.frame.minY, width: 24, height: 24)
        }
        private func makeButton(outline: String, filled: String, label: String,
                                action: Selector) -> HoverSymbolButton {
            let button = HoverSymbolButton(outline: outline, filled: filled)
            button.target = self
            button.action = action
            button.setButtonType(.momentaryChange)
            button.toolTip = label
            button.setAccessibilityLabel(label)
            return button
        }
        @objc private func editName(_ sender: Any?) { coordinator?.onEdit() }
        @objc private func confirmName(_ sender: Any?) { coordinator?.onConfirm() }
        @objc private func cancelName(_ sender: Any?) { coordinator?.onCancel() }
    }

    /// One native text control for both display and editing. Switching modes therefore cannot
    /// change the glyph origin, baseline or height; only editability and first responder change.
    final class InlineNameEditorView: NSView {
        let field = NSTextField(frame: .zero)
        let controls = RenameControlsView(frame: .zero)
        private var textWidth: CGFloat = 0
        private var editing = false

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            field.font = .systemFont(ofSize: 26, weight: .bold)
            field.isBordered = false
            field.drawsBackground = false
            field.focusRingType = .none
            field.lineBreakMode = .byClipping
            field.maximumNumberOfLines = 1
            field.cell?.wraps = false
            field.cell?.isScrollable = true
            addSubview(field)
            addSubview(controls, positioned: .above, relativeTo: field)
        }
        required init?(coder: NSCoder) { fatalError() }
        func update(textWidth: CGFloat, editing: Bool) {
            self.textWidth = textWidth
            self.editing = editing
            controls.setEditing(editing)
            needsLayout = true
        }
        override func layout() {
            super.layout()
            field.frame = NSRect(x: 0, y: 0, width: textWidth, height: bounds.height)
            controls.frame = NSRect(x: textWidth + 3, y: 0, width: editing ? 56 : 24, height: bounds.height)
            if let font = field.font {
                // Where the field draws its baseline, measured from the top of both views.
                let baseline = field.cell?.drawingRect(forBounds: field.bounds).minY ?? 0
                controls.xHeightTop = (field.isFlipped ? baseline : 0) + ceil(font.ascender) - font.xHeight - 0.5
            }
        }
    }

    final class HoverSymbolButton: NSButton {
        private let outline: String
        private let filled: String
        private var tracking: NSTrackingArea?
        private var hovered = false { didSet { if hovered != oldValue { refresh() } } }
        private let glyphView = NSImageView()

        init(outline: String, filled: String) {
            self.outline = outline; self.filled = filled
            super.init(frame: .zero)
            isBordered = false
            imagePosition = .imageOnly
            focusRingType = .none
            addSubview(glyphView)
            refresh()
        }
        required init?(coder: NSCoder) { fatalError() }
        override func layout() { super.layout(); glyphView.frame = bounds }
        // The animated image view must never become the event target. AppKit has already established
        // that the point lies in this subview before asking it to resolve the deepest hit.
        override func hitTest(_ point: NSPoint) -> NSView? { self }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let next = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp], owner: self)
            addTrackingArea(next); tracking = next
        }
        override func mouseEntered(with event: NSEvent) { hovered = true }
        override func mouseExited(with event: NSEvent) { hovered = false }
        func playAppear() {
            if #available(macOS 14.0, *) {
                glyphView.addSymbolEffect(.disappear, options: .default, animated: false)
                DispatchQueue.main.async { [weak self] in self?.glyphView.addSymbolEffect(.appear) }
            } else {
                alphaValue = 0
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.25; animator().alphaValue = 1
                }
            }
        }
        func playDisappear(completion: @escaping () -> Void) {
            if #available(macOS 14.0, *) {
                glyphView.addSymbolEffect(.disappear)
            } else {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.25; animator().alphaValue = 0
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { completion() }
        }
        private func refresh() {
            if #available(macOS 11.0, *) {
                glyphView.image = NSImage(systemSymbolName: hovered ? filled : outline, accessibilityDescription: nil)
                glyphView.symbolConfiguration = .init(pointSize: 15, weight: .regular)
            }
            glyphView.contentTintColor = hovered ? .white : .secondaryLabelColor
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
