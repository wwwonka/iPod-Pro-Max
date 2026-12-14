#if canImport(AppKitBackend)
import AppKit
import AppLogic
import MacTheme

// MARK: Banner

final class PageBannerView: PageBlockView {
    private let box = PageBoxView()
    private let icon = NSImageView()
    private let title = PageStyle.label("", weight: .bold)
    private let text = PageStyle.wrapping("", size: PageControlStyle.bodySize)

    override init() {
        super.init()
        box.translatesAutoresizingMaskIntoConstraints = false
        let labels = PageStyle.stack([title, text], vertical: true, spacing: PageControlStyle.noticeLabelGap)
        let row = PageStyle.stack([icon, labels], vertical: false, spacing: PageControlStyle.noticeGap, alignment: .top)
        PageStyle.pin(box, to: self)
        PageStyle.pin(row, to: box, side: PageControlStyle.bannerInset, vertical: PageControlStyle.bannerInset)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func accepts(_ block: PageBlock) -> Bool { if case .banner = block { return true }; return false }
    override func update(_ block: PageBlock) {
        guard case let .banner(_, tone, symbol, titleText, body) = block else { return }
        let color = PageStyle.color(tone)
        box.fill = color.withAlphaComponent(PageControlStyle.boxStroke)
        box.needsDisplay = true
        if #available(macOS 11, *) {
            icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            icon.symbolConfiguration = .init(pointSize: PageControlStyle.bannerSymbolSize, weight: .regular)
        }
        icon.contentTintColor = color
        title.stringValue = titleText
        text.stringValue = body
    }
}

// MARK: Status

final class PageStatusView: PageBlockView {
    private let box = PageBoxView()
    private let title = PageStyle.label("", weight: .bold)
    private let text = PageStyle.label("", size: PageControlStyle.bodySize, color: .secondaryLabelColor)
    private lazy var button = PageStyle.button(PageButton(id: "", title: ""), target: self, action: #selector(press))

    override init() {
        super.init()
        box.translatesAutoresizingMaskIntoConstraints = false
        text.maximumNumberOfLines = 2
        let labels = PageStyle.stack([title, text], vertical: true, spacing: PageControlStyle.noticeLabelGap)
        let row = PageStyle.stack([labels, NSView(), button], vertical: false, spacing: PageControlStyle.noticeGap)
        PageStyle.pin(box, to: self)
        PageStyle.pin(row, to: box, side: PageControlStyle.statusSideInset, vertical: PageControlStyle.statusVerticalInset)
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

// MARK: Buttons

final class PageButtonsView: PageBlockView {
    private let row = PageStyle.stack([], vertical: false, spacing: PageControlStyle.buttonGap)
    private var ids: [String] = []

    override init() {
        super.init()
        PageStyle.pin(row, to: self)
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
