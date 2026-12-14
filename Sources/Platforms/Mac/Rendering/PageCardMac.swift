#if canImport(AppKitBackend)
import AppKit
import AppLogic
import MacTheme

// MARK: Card and rows

final class PageCardView: PageBlockView {
    private let title = PageStyle.label("", weight: .bold)
    private let box = PageBoxView()
    private let rows = PageStyle.stack([], vertical: true, spacing: PageControlStyle.cardRowGap)
    private var rowViews: [String: PageRowView] = [:]

    override init() {
        super.init()
        box.translatesAutoresizingMaskIntoConstraints = false
        PageStyle.pin(rows, to: box, side: PageControlStyle.cardInset, vertical: PageControlStyle.cardInset)
        let column = PageStyle.stack([title, box], vertical: true, spacing: PageControlStyle.cardTitleGap)
        PageStyle.pin(column, to: self)
        NSLayoutConstraint.activate([
            box.widthAnchor.constraint(equalTo: column.widthAnchor),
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
    func setIndent(_ indent: Bool) { leading?.constant = indent ? PageControlStyle.rowIndent : 0 }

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
    private let label = PageStyle.label("")
    private let options = PageStyle.stack([], vertical: true, spacing: PageControlStyle.radioGap)
    private var titles: [String] = []
    private var id = ""
    override init() {
        super.init()
        host(PageStyle.stack([label, options], vertical: false, spacing: PageControlStyle.choiceGap, alignment: .top), fill: false)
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
    private let label = PageStyle.label("")
    private let popUp = NSPopUpButton()
    private var id = ""
    override init() {
        super.init()
        popUp.target = self
        popUp.action = #selector(choose)
        host(PageStyle.stack([label, popUp], vertical: false, spacing: PageControlStyle.choiceGap), fill: false)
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
    private let text = PageStyle.wrapping("", size: PageControlStyle.captionSize)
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
#endif
