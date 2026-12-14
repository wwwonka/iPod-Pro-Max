#if canImport(AppKitBackend)
    import AppKit
    import AppKitBackend
    import AppLogic
    import SwiftCrossUI

    /// Draws a `PageSpec` with AppKit controls in a native scroll view.
    ///
    /// SwiftCrossUI only places this one view; AppKit lays out and scrolls the page. Each element is
    /// kept by its id and updated in place, so a toggle changes one checkbox and a resize is
    /// AppKit's own (the page is flipped: its top stays put).
    struct NativePage: NSViewRepresentable {
        var spec: PageSpec
        /// Where the content starts below the top of the window (it scrolls under the toolbar).
        var topInset: Double
        /// Extra height under the toolbar where the scrolled content is reflected (e.g. a tab strip).
        var reflectionBand: Double = 0
        var onEvent: (PageEvent) -> Void

        func makeNSView(context: Context) -> PageScrollView {
            PageScrollView(topInset: CGFloat(topInset), reflectionBand: CGFloat(reflectionBand))
        }
        func updateNSView(_ view: PageScrollView, context: Context) {
            view.send = onEvent
            view.apply(spec)
        }
        func sizeThatFits(_ proposal: ProposedViewSize, nsView: PageScrollView, context: Context) -> ViewSize {
            ViewSize(proposal.width ?? 760, proposal.height ?? 500)
        }
    }

    // MARK: Scroll view and document

    @MainActor
    final class PageScrollView: NSScrollView {
        var send: (PageEvent) -> Void = { _ in }
        private let document = PageFlippedView()
        private let stack = NSStackView()
        private var blocks: [String: PageBlockView] = [:]
        private var current: PageSpec?
        private let reflectionBand: CGFloat

        init(topInset: CGFloat, reflectionBand: CGFloat) {
            self.reflectionBand = reflectionBand
            super.init(frame: .zero)
            drawsBackground = false
            hasVerticalScroller = true
            autohidesScrollers = true
            // The content's own inset clears the toolbar; the scroller starts under it.
            automaticallyAdjustsContentInsets = false
            contentInsets = NSEdgeInsets()
            scrollerInsets = NSEdgeInsets(top: CGFloat(titleBarHeight), left: 0, bottom: 0, right: 0)

            document.translatesAutoresizingMaskIntoConstraints = false
            documentView = document
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 20
            stack.translatesAutoresizingMaskIntoConstraints = false
            document.addSubview(stack)
            let clip = contentView
            let fill = stack.widthAnchor.constraint(equalTo: document.widthAnchor, constant: -48)
            fill.priority = .defaultHigh
            NSLayoutConstraint.activate([
                document.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
                document.trailingAnchor.constraint(equalTo: clip.trailingAnchor),
                document.topAnchor.constraint(equalTo: clip.topAnchor),
                document.heightAnchor.constraint(greaterThanOrEqualTo: clip.heightAnchor),
                stack.topAnchor.constraint(equalTo: document.topAnchor, constant: topInset),
                stack.bottomAnchor.constraint(lessThanOrEqualTo: document.bottomAnchor, constant: -24),
                stack.centerXAnchor.constraint(equalTo: document.centerXAnchor),
                stack.widthAnchor.constraint(lessThanOrEqualToConstant: 760),
                stack.widthAnchor.constraint(lessThanOrEqualTo: document.widthAnchor, constant: -48),
                fill,
            ])
            // The document is as tall as its content (or the window, whichever is taller).
            let hug = document.heightAnchor.constraint(equalTo: stack.heightAnchor, constant: topInset + 24)
            hug.priority = .defaultLow
            hug.isActive = true
        }
        required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // The scroller runs to the bottom: the panel's corners stay square while this page shows.
            MacChrome.shared.setSquarePanelCorners(window != nil)
            guard window != nil else { return }
            // Every arrival shows the page's top.
            contentView.scroll(to: .zero)
            ContentReflectionView.register(self, includesToolbar: true, extraBand: reflectionBand)
            ContentReflectionView.refreshToolbarMask()
        }

        /// The toolbar reflection clips this view to the part below the bar, measured in the
        /// window: it's measured again whenever the page takes a new size (it arrives at 0×0).
        private var measuredSize: NSSize = .zero
        override func layout() {
            super.layout()
            guard bounds.size != measuredSize, window != nil else { return }
            measuredSize = bounds.size
            ContentReflectionView.refreshToolbarMask()
        }

        func apply(_ spec: PageSpec) {
            guard spec != current else { return }
            current = spec
            var views: [PageBlockView] = []
            var kept: [String: PageBlockView] = [:]
            for block in spec.blocks {
                let view = blocks[block.id].flatMap { $0.accepts(block) ? $0 : nil } ?? Self.make(block)
                view.send = { [weak self] in self?.send($0) }
                view.update(block)
                kept[block.id] = view
                views.append(view)
            }
            blocks = kept
            if stack.arrangedSubviews != views as [NSView] {
                stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
                for view in views {
                    stack.addArrangedSubview(view)
                    if view.fillsWidth { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
                }
            }
            ContentReflectionView.refreshToolbarMask()
        }

        private static func make(_ block: PageBlock) -> PageBlockView {
            switch block {
            case .header: return PageHeaderView()
            case .banner: return PageBannerView()
            case .storage: return PageStorageView()
            case .status: return PageStatusView()
            case .card: return PageCardView()
            case .buttons: return PageButtonsView()
            }
        }
    }

    final class PageFlippedView: NSView {
        override var isFlipped: Bool { true }
    }

    /// One element of a page, updated in place.
    @MainActor
    class PageBlockView: NSView {
        var send: (PageEvent) -> Void = { _ in }
        var fillsWidth: Bool { true }
        init() {
            super.init(frame: .zero)
            translatesAutoresizingMaskIntoConstraints = false
        }
        required init?(coder: NSCoder) { fatalError() }
        func accepts(_ block: PageBlock) -> Bool { false }
        func update(_ block: PageBlock) {}
    }

    // MARK: Shared drawing

    @MainActor
    enum PageStyle {
        static func color(_ tone: PageTone) -> NSColor {
            switch tone {
            case .accent: return .controlAccentColor
            case .purple: return .systemPurple
            case .orange: return .systemOrange
            case .pink: return .systemPink
            case .green: return .systemGreen
            case .gray: return NSColor.systemGray.withAlphaComponent(0.6)
            case .red: return .systemRed
            case .free: return NSColor.secondaryLabelColor.withAlphaComponent(0.3)
            }
        }
        static func label(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor = .labelColor) -> NSTextField {
            let field = NSTextField(labelWithString: text)
            field.font = .systemFont(ofSize: size, weight: weight)
            field.textColor = color
            field.lineBreakMode = .byTruncatingTail
            return field
        }
        static func wrapping(_ text: String, size: CGFloat, color: NSColor = .secondaryLabelColor) -> NSTextField {
            let field = NSTextField(wrappingLabelWithString: text)
            field.font = .systemFont(ofSize: size)
            field.textColor = color
            field.isSelectable = false
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            return field
        }
        static func symbol(_ name: String, pointSize: CGFloat, color: NSColor) -> NSImageView {
            let view = NSImageView()
            if #available(macOS 11, *) {
                view.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
                view.symbolConfiguration = .init(pointSize: pointSize, weight: .regular)
            }
            view.contentTintColor = color
            return view
        }
        static func stack(_ views: [NSView], vertical: Bool, spacing: CGFloat, alignment: NSLayoutConstraint.Attribute? = nil) -> NSStackView {
            let stack = NSStackView(views: views)
            stack.orientation = vertical ? .vertical : .horizontal
            stack.spacing = spacing
            stack.alignment = alignment ?? (vertical ? .leading : .centerY)
            stack.translatesAutoresizingMaskIntoConstraints = false
            return stack
        }
        /// SwiftUI's GroupBox look: a lightly filled, finely bordered rounded box.
        static func styleBox(_ view: NSView, fill: NSColor? = nil) {
            view.wantsLayer = true
            view.layer?.cornerRadius = 8
            view.layer?.borderWidth = 1
            // Called from `updateLayer`, where AppKit has made the view's appearance current.
            view.layer?.backgroundColor = (fill ?? NSColor.labelColor.withAlphaComponent(0.04)).cgColor
            view.layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor
        }
        static func button(_ spec: PageButton, target: AnyObject, action: Selector) -> NSButton {
            let button = NSButton(title: spec.title, target: target, action: action)
            button.bezelStyle = .rounded
            configure(button, spec)
            return button
        }
        static func configure(_ button: NSButton, _ spec: PageButton) {
            if button.title != spec.title { button.title = spec.title }
            if let icon = spec.icon, #available(macOS 11, *) {
                button.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
                button.imagePosition = .imageLeading
            } else {
                button.image = nil
            }
            button.isEnabled = spec.enabled
            button.toolTip = spec.help
            button.identifier = NSUserInterfaceItemIdentifier(spec.id)
            button.bezelColor = spec.prominent ? .controlAccentColor : nil
        }
    }

    /// A box whose colours follow light and dark mode.
    final class PageBoxView: NSView {
        var fill: NSColor?
        override var wantsUpdateLayer: Bool { true }
        override func updateLayer() { PageStyle.styleBox(self, fill: fill) }
    }

    // MARK: Header

    final class PageHeaderView: PageBlockView, NSTextFieldDelegate {
        private let icon = MacVolumeIconImageView(side: CGFloat(MacVolumeIcon.side))
        private let editor = InlineNameEditorView(frame: .zero)
        private let controls = MacRenameControls.Coordinator()
        private let subtitle = PageStyle.label("", size: 13, color: .secondaryLabelColor)
        private let details = PageStyle.stack([], vertical: false, spacing: 12)
        private var editorWidth: NSLayoutConstraint!
        private var name = ""
        private var detailSpecs: [PageDetail] = []
        private var editing = false
        private let nameFormatter = DeviceNameFormatter()

        override init() {
            super.init()
            editor.translatesAutoresizingMaskIntoConstraints = false
            editorWidth = editor.widthAnchor.constraint(equalToConstant: 100)
            NSLayoutConstraint.activate([editorWidth, editor.heightAnchor.constraint(equalToConstant: 34)])
            editor.field.delegate = self
            editor.field.target = self
            editor.field.action = #selector(submit)
            editor.controls.coordinator = controls
            controls.onEdit = { [weak self] in self?.setEditing(true) }
            controls.onConfirm = { [weak self] in self?.submit() }
            controls.onCancel = { [weak self] in self?.setEditing(false) }
            let labels = PageStyle.stack([editor, subtitle, details], vertical: true, spacing: 4)
            labels.setCustomSpacing(0, after: editor)
            let row = PageStyle.stack([icon, labels], vertical: false, spacing: 10)
            addSubview(row)
            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
                row.topAnchor.constraint(equalTo: topAnchor), row.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }
        required init?(coder: NSCoder) { fatalError() }

        override func accepts(_ block: PageBlock) -> Bool { if case .header = block { return true }; return false }
        override func update(_ block: PageBlock) {
            guard case let .header(header) = block else { return }
            icon.configure(volumeRoot: URL(fileURLWithPath: header.volumePath), device: header.device)
            nameFormatter.rules = header.nameRules
            if editor.field.formatter !== nameFormatter { editor.field.formatter = nameFormatter }
            name = header.name
            editor.controls.isHidden = !header.renamable
            if !editing, editor.field.stringValue != name { editor.field.stringValue = name }
            if subtitle.stringValue != header.subtitle { subtitle.stringValue = header.subtitle }
            if detailSpecs != header.details {
                detailSpecs = header.details
                details.arrangedSubviews.forEach { $0.removeFromSuperview() }
                for detail in header.details {
                    var parts: [NSView] = []
                    if let symbol = detail.icon { parts.append(PageStyle.symbol(symbol, pointSize: 10, color: .tertiaryLabelColor)) }
                    parts.append(PageStyle.label(detail.text, size: 10, color: .tertiaryLabelColor))
                    details.addArrangedSubview(PageStyle.stack(parts, vertical: false, spacing: 4))
                }
            }
            resize()
        }

        private func resize() {
            let font = NSFont.systemFont(ofSize: 26, weight: .bold)
            let text = editing ? editor.field.stringValue : name
            let measured = (text as NSString).size(withAttributes: [.font: font]).width
            let width = max(72, min(520, ceil(measured) + 4))
            editor.update(textWidth: width, editing: editing)
            editorWidth.constant = max(320, width) + 59
        }

        private func setEditing(_ on: Bool) {
            guard on != editing else { return }
            editing = on
            let field = editor.field
            field.isEditable = on
            field.isSelectable = on
            if on {
                window?.makeFirstResponder(field)
                field.currentEditor()?.selectedRange = NSRange(location: 0, length: field.stringValue.utf16.count)
            } else {
                if field.currentEditor() != nil { window?.makeFirstResponder(nil) }
                field.stringValue = name
            }
            resize()
        }

        @objc private func submit() {
            guard editing else { return }
            let proposed = editor.field.stringValue.trimmingCharacters(in: .whitespaces)
            setEditing(false)
            guard !proposed.isEmpty, proposed != name else { return }
            name = proposed
            editor.field.stringValue = proposed
            resize()
            send(.renamed(proposed))
        }

        func controlTextDidChange(_ obj: Notification) { resize() }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            // Escape reaches a field editor as `complete:` (Command-period as `cancelOperation:`):
            // either one leaves the name as it was before editing.
            if selector == #selector(NSResponder.cancelOperation(_:)) || selector == #selector(NSResponder.complete(_:)) {
                setEditing(false)
                return true
            }
            return false
        }
    }

    // MARK: Banner

    final class PageBannerView: PageBlockView {
        private let box = PageBoxView()
        private let icon = NSImageView()
        private let title = PageStyle.label("", size: 13, weight: .bold)
        private let text = PageStyle.wrapping("", size: 12)

        override init() {
            super.init()
            box.translatesAutoresizingMaskIntoConstraints = false
            addSubview(box)
            let labels = PageStyle.stack([title, text], vertical: true, spacing: 3)
            let row = PageStyle.stack([icon, labels], vertical: false, spacing: 12, alignment: .top)
            box.addSubview(row)
            NSLayoutConstraint.activate([
                box.leadingAnchor.constraint(equalTo: leadingAnchor), box.trailingAnchor.constraint(equalTo: trailingAnchor),
                box.topAnchor.constraint(equalTo: topAnchor), box.bottomAnchor.constraint(equalTo: bottomAnchor),
                row.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 14), row.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -14),
                row.topAnchor.constraint(equalTo: box.topAnchor, constant: 14), row.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -14),
            ])
        }
        required init?(coder: NSCoder) { fatalError() }
        override func accepts(_ block: PageBlock) -> Bool { if case .banner = block { return true }; return false }
        override func update(_ block: PageBlock) {
            guard case let .banner(_, tone, symbol, titleText, body) = block else { return }
            let color = PageStyle.color(tone)
            box.fill = color.withAlphaComponent(0.08)
            box.needsDisplay = true
            if #available(macOS 11, *) {
                icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
                icon.symbolConfiguration = .init(pointSize: 15, weight: .regular)
            }
            icon.contentTintColor = color
            title.stringValue = titleText
            text.stringValue = body
        }
    }

    // MARK: Storage

    final class PageStorageView: PageBlockView {
        private let bar = StorageBarView(total: 0, values: [])
        private let legend = PageFlowView(spacing: 18, lineSpacing: 6)
        private let warning = PageStyle.label("", size: 10, color: .systemOrange)
        private var shown: PageStorage?

        override init() {
            super.init()
            bar.translatesAutoresizingMaskIntoConstraints = false
            let column = PageStyle.stack([bar, legend, warning], vertical: true, spacing: 8)
            addSubview(column)
            NSLayoutConstraint.activate([
                column.leadingAnchor.constraint(equalTo: leadingAnchor), column.trailingAnchor.constraint(equalTo: trailingAnchor),
                column.topAnchor.constraint(equalTo: topAnchor), column.bottomAnchor.constraint(equalTo: bottomAnchor),
                bar.heightAnchor.constraint(equalToConstant: 18), bar.widthAnchor.constraint(equalTo: column.widthAnchor),
                legend.widthAnchor.constraint(equalTo: column.widthAnchor),
            ])
        }
        required init?(coder: NSCoder) { fatalError() }
        override func accepts(_ block: PageBlock) -> Bool { if case .storage = block { return true }; return false }
        override func update(_ block: PageBlock) {
            guard case let .storage(storage) = block, storage != shown else { return }
            shown = storage
            bar.update(total: storage.total, values: storage.segments.map(\.bytes), colors: storage.segments.map { PageStyle.color($0.tone) })
            var items: [NSView] = []
            for item in storage.legend {
                let dot = PageDotView(color: PageStyle.color(item.tone))
                var parts: [NSView] = [dot, PageStyle.label(item.name, size: 10, weight: .bold), PageStyle.label(item.value, size: 10)]
                if let detail = item.detail { parts.append(PageStyle.label("(\(detail))", size: 10, color: .secondaryLabelColor)) }
                items.append(PageStyle.stack(parts, vertical: false, spacing: 5))
            }
            if let total = storage.totalLabel { items.append(PageStyle.label(total, size: 10, color: .secondaryLabelColor)) }
            legend.setItems(items)
            warning.stringValue = storage.warning.map { "⚠︎ " + $0 } ?? ""
            warning.isHidden = storage.warning == nil
        }
    }

    /// Items side by side, wrapping onto a new line where the width runs out (never truncated).
    final class PageFlowView: NSView {
        private let spacing: CGFloat
        private let lineSpacing: CGFloat
        private var items: [NSView] = []
        private var laidOutHeight: CGFloat = 0
        init(spacing: CGFloat, lineSpacing: CGFloat) {
            self.spacing = spacing
            self.lineSpacing = lineSpacing
            super.init(frame: .zero)
            translatesAutoresizingMaskIntoConstraints = false
        }
        required init?(coder: NSCoder) { fatalError() }
        override var isFlipped: Bool { true }
        func setItems(_ views: [NSView]) {
            items.forEach { $0.removeFromSuperview() }
            items = views
            for view in views {
                view.translatesAutoresizingMaskIntoConstraints = true
                addSubview(view)
            }
            needsLayout = true
            invalidateIntrinsicContentSize()
        }
        override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: laidOutHeight) }
        override func layout() {
            super.layout()
            var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0
            for view in items {
                let size = view.fittingSize
                if x > 0, x + size.width > bounds.width { x = 0; y += line + lineSpacing; line = 0 }
                view.frame = NSRect(x: x, y: y, width: size.width, height: size.height)
                x += size.width + spacing
                line = max(line, size.height)
            }
            let height = items.isEmpty ? 0 : y + line
            if height != laidOutHeight {
                laidOutHeight = height
                invalidateIntrinsicContentSize()
            }
        }
    }

    final class PageDotView: NSView {
        private let color: NSColor
        init(color: NSColor) {
            self.color = color
            super.init(frame: .zero)
            translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: 8), heightAnchor.constraint(equalToConstant: 8)])
        }
        required init?(coder: NSCoder) { fatalError() }
        override func draw(_ dirtyRect: NSRect) { color.setFill(); NSBezierPath(ovalIn: bounds).fill() }
    }

    // MARK: Status

    final class PageStatusView: PageBlockView {
        private let box = PageBoxView()
        private let title = PageStyle.label("", size: 13, weight: .bold)
        private let text = PageStyle.label("", size: 12, color: .secondaryLabelColor)
        private lazy var button = PageStyle.button(PageButton(id: "", title: ""), target: self, action: #selector(press))

        override init() {
            super.init()
            box.translatesAutoresizingMaskIntoConstraints = false
            addSubview(box)
            text.maximumNumberOfLines = 2
            let labels = PageStyle.stack([title, text], vertical: true, spacing: 3)
            let row = PageStyle.stack([labels, NSView(), button], vertical: false, spacing: 12)
            box.addSubview(row)
            NSLayoutConstraint.activate([
                box.leadingAnchor.constraint(equalTo: leadingAnchor), box.trailingAnchor.constraint(equalTo: trailingAnchor),
                box.topAnchor.constraint(equalTo: topAnchor), box.bottomAnchor.constraint(equalTo: bottomAnchor),
                row.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 12), row.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -12),
                row.topAnchor.constraint(equalTo: box.topAnchor, constant: 10), row.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -10),
            ])
        }
        required init?(coder: NSCoder) { fatalError() }
        override func accepts(_ block: PageBlock) -> Bool { if case .status = block { return true }; return false }
        override func update(_ block: PageBlock) {
            guard case let .status(_, titleText, body, spec) = block else { return }
            if title.stringValue != titleText { title.stringValue = titleText }
            if text.stringValue != body { text.stringValue = body }
            PageStyle.configure(button, spec)
        }
        @objc private func press(_ sender: NSButton) { send(.pressed(sender.identifier?.rawValue ?? "")) }
    }

    // MARK: Card and rows

    final class PageCardView: PageBlockView {
        private let title = PageStyle.label("", size: 13, weight: .bold)
        private let box = PageBoxView()
        private let rows = PageStyle.stack([], vertical: true, spacing: 10)
        private var rowViews: [String: PageRowView] = [:]

        override init() {
            super.init()
            box.translatesAutoresizingMaskIntoConstraints = false
            box.addSubview(rows)
            let column = PageStyle.stack([title, box], vertical: true, spacing: 6)
            addSubview(column)
            NSLayoutConstraint.activate([
                column.leadingAnchor.constraint(equalTo: leadingAnchor), column.trailingAnchor.constraint(equalTo: trailingAnchor),
                column.topAnchor.constraint(equalTo: topAnchor), column.bottomAnchor.constraint(equalTo: bottomAnchor),
                box.widthAnchor.constraint(equalTo: column.widthAnchor),
                rows.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 12), rows.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -12),
                rows.topAnchor.constraint(equalTo: box.topAnchor, constant: 12), rows.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -12),
            ])
        }
        required init?(coder: NSCoder) { fatalError() }
        override func accepts(_ block: PageBlock) -> Bool { if case .card = block { return true }; return false }
        override func update(_ block: PageBlock) {
            guard case let .card(_, titleText, specs, enabled) = block else { return }
            title.stringValue = titleText ?? ""
            title.isHidden = titleText == nil
            var views: [NSView] = []
            var kept: [String: PageRowView] = [:]
            for spec in specs {
                let view = rowViews[spec.id].flatMap { $0.accepts(spec) ? $0 : nil } ?? PageRowView.make(spec)
                view.send = { [weak self] in self?.send($0) }
                view.update(spec, cardEnabled: enabled)
                kept[spec.id] = view
                views.append(view)
            }
            rowViews = kept
            if rows.arrangedSubviews != views {
                rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
                for view in views {
                    rows.addArrangedSubview(view)
                    view.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
                }
            }
        }
    }

    /// One row of a card. Indented rows start 20 points in, under the choice they belong to.
    @MainActor
    class PageRowView: NSView {
        var send: (PageEvent) -> Void = { _ in }
        private var leading: NSLayoutConstraint?
        init() {
            super.init(frame: .zero)
            translatesAutoresizingMaskIntoConstraints = false
        }
        required init?(coder: NSCoder) { fatalError() }
        func accepts(_ row: PageRow) -> Bool { false }
        func update(_ row: PageRow, cardEnabled: Bool) {}

        /// Places the row's control, flush right when `fill` is set (wrapping text).
        func host(_ content: NSView, fill: Bool) {
            content.translatesAutoresizingMaskIntoConstraints = false
            addSubview(content)
            let leading = content.leadingAnchor.constraint(equalTo: leadingAnchor)
            self.leading = leading
            NSLayoutConstraint.activate([
                leading,
                fill ? content.trailingAnchor.constraint(equalTo: trailingAnchor) : content.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
                content.topAnchor.constraint(equalTo: topAnchor), content.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }
        func setIndent(_ indent: Bool) { leading?.constant = indent ? 20 : 0 }

        static func make(_ row: PageRow) -> PageRowView {
            switch row {
            case .toggle: return PageToggleRow()
            case let .choice(_, _, _, _, style): return style == .radio ? PageRadioRow() : PageMenuRow()
            case .caption: return PageCaptionRow()
            case .divider: return PageDividerRow()
            }
        }
    }

    final class PageToggleRow: PageRowView {
        private let box = NSButton(checkboxWithTitle: "", target: nil, action: nil)
        override init() {
            super.init()
            box.target = self
            box.action = #selector(toggle)
            host(box, fill: false)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func accepts(_ row: PageRow) -> Bool { if case .toggle = row { return true }; return false }
        override func update(_ row: PageRow, cardEnabled: Bool) {
            guard case let .toggle(id, title, isOn, enabled, indent) = row else { return }
            box.identifier = NSUserInterfaceItemIdentifier(id)
            if box.title != title { box.title = title }
            box.state = isOn ? .on : .off
            box.isEnabled = enabled && cardEnabled
            setIndent(indent)
        }
        @objc private func toggle(_ sender: NSButton) { send(.toggled(sender.identifier?.rawValue ?? "", sender.state == .on)) }
    }

    final class PageRadioRow: PageRowView {
        private let label = PageStyle.label("", size: 13)
        private let options = PageStyle.stack([], vertical: true, spacing: 6)
        private var titles: [String] = []
        private var id = ""
        override init() {
            super.init()
            host(PageStyle.stack([label, options], vertical: false, spacing: 8, alignment: .top), fill: false)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func accepts(_ row: PageRow) -> Bool { if case .choice(_, _, _, _, .radio) = row { return true }; return false }
        override func update(_ row: PageRow, cardEnabled: Bool) {
            guard case let .choice(id, labelText, titles, selected, _) = row else { return }
            self.id = id
            label.stringValue = labelText
            label.isHidden = labelText.isEmpty
            if titles != self.titles {
                self.titles = titles
                options.arrangedSubviews.forEach { $0.removeFromSuperview() }
                for (index, title) in titles.enumerated() {
                    let button = NSButton(radioButtonWithTitle: title, target: self, action: #selector(choose))
                    button.tag = index
                    options.addArrangedSubview(button)
                }
            }
            for case let (index, button as NSButton) in options.arrangedSubviews.enumerated() {
                button.state = index == selected ? .on : .off
                button.isEnabled = cardEnabled
            }
        }
        @objc private func choose(_ sender: NSButton) { send(.chose(id, sender.tag)) }
    }

    final class PageMenuRow: PageRowView {
        private let label = PageStyle.label("", size: 13)
        private let popUp = NSPopUpButton()
        private var id = ""
        override init() {
            super.init()
            popUp.target = self
            popUp.action = #selector(choose)
            host(PageStyle.stack([label, popUp], vertical: false, spacing: 8), fill: false)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func accepts(_ row: PageRow) -> Bool { if case .choice(_, _, _, _, .menu) = row { return true }; return false }
        override func update(_ row: PageRow, cardEnabled: Bool) {
            guard case let .choice(id, labelText, titles, selected, _) = row else { return }
            self.id = id
            label.stringValue = labelText
            label.isHidden = labelText.isEmpty
            if popUp.itemTitles != titles { popUp.removeAllItems(); popUp.addItems(withTitles: titles) }
            if popUp.indexOfSelectedItem != selected { popUp.selectItem(at: selected) }
            popUp.isEnabled = cardEnabled
        }
        @objc private func choose(_ sender: NSPopUpButton) { send(.chose(id, sender.indexOfSelectedItem)) }
    }

    final class PageCaptionRow: PageRowView {
        private let text = PageStyle.wrapping("", size: 11)
        override init() {
            super.init()
            host(text, fill: true)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func accepts(_ row: PageRow) -> Bool { if case .caption = row { return true }; return false }
        override func update(_ row: PageRow, cardEnabled: Bool) {
            guard case let .caption(_, body, indent) = row else { return }
            if text.stringValue != body { text.stringValue = body }
            setIndent(indent)
        }
    }

    final class PageDividerRow: PageRowView {
        override init() {
            super.init()
            let line = NSBox()
            line.boxType = .separator
            host(line, fill: true)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func accepts(_ row: PageRow) -> Bool { if case .divider = row { return true }; return false }
    }

    // MARK: Buttons

    final class PageButtonsView: PageBlockView {
        private let row = PageStyle.stack([], vertical: false, spacing: 12)
        private var ids: [String] = []

        override init() {
            super.init()
            addSubview(row)
            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor),
                row.topAnchor.constraint(equalTo: topAnchor), row.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }
        required init?(coder: NSCoder) { fatalError() }
        override func accepts(_ block: PageBlock) -> Bool { if case .buttons = block { return true }; return false }
        override func update(_ block: PageBlock) {
            guard case let .buttons(_, leading, trailing) = block else { return }
            let wanted = leading.map(\.id) + ["|"] + trailing.map(\.id)
            if wanted != ids {
                ids = wanted
                row.arrangedSubviews.forEach { $0.removeFromSuperview() }
                leading.forEach { row.addArrangedSubview(PageStyle.button($0, target: self, action: #selector(press))) }
                let spacer = NSView()
                spacer.setContentHuggingPriority(.init(1), for: .horizontal)
                row.addArrangedSubview(spacer)
                trailing.forEach { row.addArrangedSubview(PageStyle.button($0, target: self, action: #selector(press))) }
            }
            let specs = leading + trailing
            for case let button as NSButton in row.arrangedSubviews {
                if let spec = specs.first(where: { $0.id == button.identifier?.rawValue }) { PageStyle.configure(button, spec) }
            }
        }
        @objc private func press(_ sender: NSButton) { send(.pressed(sender.identifier?.rawValue ?? "")) }
    }
#endif
