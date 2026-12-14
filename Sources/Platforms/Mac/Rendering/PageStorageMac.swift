#if canImport(AppKitBackend)
import AppKit
import AppLogic
import MacTheme

// MARK: Storage

final class PageStorageView: PageBlockView {
    private let bar = StorageBarView(total: 0, values: [])
    private let legend = PageFlowView(spacing: PageControlStyle.legendGap, lineSpacing: PageControlStyle.legendLineGap)
    private let warning = PageStyle.label("", size: PageControlStyle.detailSize, color: .systemOrange)
    private var shown: PageStorage?

    override init() {
        super.init()
        bar.translatesAutoresizingMaskIntoConstraints = false
        let column = PageStyle.stack([bar, legend, warning], vertical: true, spacing: PageControlStyle.storageGap)
        PageStyle.pin(column, to: self)
        NSLayoutConstraint.activate([
            bar.heightAnchor.constraint(equalToConstant: PageControlStyle.storageHeight), bar.widthAnchor.constraint(equalTo: column.widthAnchor),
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
            var parts: [NSView] = [dot, PageStyle.label(item.name, size: PageControlStyle.detailSize, weight: .bold), PageStyle.label(item.value, size: PageControlStyle.detailSize)]
            if let detail = item.detailText { parts.append(PageStyle.label(detail, size: PageControlStyle.detailSize, color: .secondaryLabelColor)) }
            items.append(PageStyle.stack(parts, vertical: false, spacing: PageControlStyle.legendItemGap))
        }
        if let total = storage.totalLabel { items.append(PageStyle.label(total, size: PageControlStyle.detailSize, color: .secondaryLabelColor)) }
        legend.setItems(items)
        warning.stringValue = storage.warningText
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
        NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: PageControlStyle.dotSide), heightAnchor.constraint(equalToConstant: PageControlStyle.dotSide)])
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) { color.setFill(); NSBezierPath(ovalIn: bounds).fill() }
}
#endif
