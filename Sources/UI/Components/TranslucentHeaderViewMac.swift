#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import Foundation

/// Shared frosted glass plate, tint, top/bottom hairlines and contact shadow used by both
/// `TranslucentHeaderView` (track table column header) and `TranslucentPageHeaderBar` (Albums grid bar).
@MainActor
final class FrostedHeaderChrome {
    private final class PassThroughGlass: NSVisualEffectView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    private final class PassThroughTint: NSBox {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    private final class HairlinesView: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func draw(_ dirtyRect: NSRect) {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            NSColor.white.withAlphaComponent(isDark ? 0.16 : 0.30).setFill()
            NSRect(x: 0, y: 0, width: bounds.width, height: 0.5).fill()
            NSColor.labelColor.withAlphaComponent(isDark ? 0.12 : 0.10).setFill()
            NSRect(x: 0, y: bounds.height - 0.5, width: bounds.width, height: 0.5).fill()
        }
    }

    private let glass = PassThroughGlass()
    private let tint = PassThroughTint()
    private let hairlines = HairlinesView()
    private let contactShadow = GlassHeaderShadow()

    init(installingIn host: NSView) {
        glass.material = .underWindowBackground
        glass.blendingMode = .behindWindow
        glass.state = .active
        host.addSubview(glass)

        tint.boxType = .custom
        tint.borderWidth = 0
        tint.fillColor = GlassDepth.tintColor(for: .elevatedContent)
        host.addSubview(tint)

        host.addSubview(hairlines)
    }

    func layout(in host: NSView, scrollView: NSScrollView?, drawHairlines: Bool) {
        glass.frame = host.bounds
        tint.frame = host.bounds
        hairlines.isHidden = !drawHairlines
        if drawHairlines {
            hairlines.frame = host.bounds
            hairlines.needsDisplay = true
        }
        placeContactShadow(for: host, in: scrollView)
    }

    func hideShadow() {
        contactShadow.isHidden = true
    }

    func placeContactShadow(for host: NSView, in scroll: NSScrollView?) {
        guard host.window != nil, let scroll else {
            contactShadow.removeFromSuperview()
            return
        }
        if contactShadow.superview !== scroll {
            contactShadow.removeFromSuperview()
            contactShadow.wantsLayer = true
            scroll.addSubview(contactShadow, positioned: .above, relativeTo: nil)
        }
        let headerRect = host.convert(host.bounds, to: scroll)
        let content = scroll.contentView.frame
        let height: CGFloat = 8
        let y = scroll.isFlipped ? headerRect.maxY : headerRect.minY - height
        let rect = NSRect(x: content.minX, y: y, width: content.width, height: height)
        if contactShadow.frame != rect { contactShadow.frame = rect }
        contactShadow.isHidden = host.isHiddenOrHasHiddenAncestor || host.bounds.height <= 0
    }
}

/// Translucent table column header matching the frosted surface instead of an opaque system bar.
final class TranslucentHeaderView: NSTableHeaderView {
    private final class HeaderLabelsView: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func draw(_ dirtyRect: NSRect) {
            guard let header = superview as? NSTableHeaderView, let table = header.tableView else { return }
            let count = table.tableColumns.count
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let dividerColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.12 : 0.10)
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            for col in 0..<count {
                let tableColumn = table.tableColumns[col]
                guard !tableColumn.isHidden else { continue }
                let rect = header.headerRect(ofColumn: col)
                guard !rect.isEmpty, rect.intersects(dirtyRect) else { continue }
                if let index = Int(tableColumn.identifier.rawValue), columns.indices.contains(index),
                   columns[index].id == "favorite" || columns[index].id == "sync" {
                    continue
                }
                let padded = rect.insetBy(dx: 6, dy: 0)
                let font = tableColumn.headerCell.font ?? NSFont.systemFont(ofSize: 11, weight: .medium)
                let textHeight = ceil(font.ascender - font.descender)
                paragraph.alignment = (Int(tableColumn.identifier.rawValue).flatMap { columns.indices.contains($0) ? columns[$0].id : nil } == "time") ? .right : .left
                let centered = NSRect(x: padded.minX,
                                      y: rect.minY + ((rect.height - textHeight) / 2).rounded(),
                                      width: max(0, padded.width),
                                      height: textHeight)
                (tableColumn.title as NSString).draw(in: centered, withAttributes: [
                    .font: font,
                    .foregroundColor: NSColor.secondaryLabelColor,
                    .paragraphStyle: paragraph,
                ])
                if col < count - 1 {
                    dividerColor.setFill()
                    NSRect(x: rect.maxX - 0.5, y: 6, width: 1, height: max(0, bounds.height - 12)).fill()
                }
            }
            NSColor.white.withAlphaComponent(isDark ? 0.16 : 0.30).setFill()
            NSRect(x: 0, y: 0, width: bounds.width, height: 0.5).fill()
            dividerColor.setFill()
            NSRect(x: 0, y: bounds.height - 0.5, width: bounds.width, height: 0.5).fill()
        }
    }

    private var chrome: FrostedHeaderChrome!
    private let labels = HeaderLabelsView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        chrome = FrostedHeaderChrome(installingIn: self)
        addSubview(labels)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isOpaque: Bool { false }
    override func draw(_ dirtyRect: NSRect) {}
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        chrome.placeContactShadow(for: self, in: enclosingScrollView)
    }
    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        chrome.placeContactShadow(for: self, in: enclosingScrollView)
    }
    override func viewDidHide() { super.viewDidHide(); chrome.hideShadow() }
    override func viewDidUnhide() { super.viewDidUnhide(); chrome.placeContactShadow(for: self, in: enclosingScrollView) }
    override func setNeedsDisplay(_ invalidRect: NSRect) {
        super.setNeedsDisplay(invalidRect)
        labels.needsDisplay = true
    }
    override func layout() {
        super.layout()
        // `HeaderLabelsView` draws the top/bottom hairlines together with column dividers.
        chrome.layout(in: self, scrollView: enclosingScrollView, drawHairlines: false)
        labels.frame = bounds
        labels.needsDisplay = true
    }
}

/// Frosted sub-toolbar bar for grid/collection pages (e.g. Albums) with a centered title and trailing control.
@MainActor
final class TranslucentPageHeaderBar: NSView {
    static let height: CGFloat = 28

    private var chrome: FrostedHeaderChrome!
    private let titleLabel = NSTextField(labelWithString: "")
    private weak var targetScrollView: NSScrollView?
    var trailingControl: NSView? {
        didSet {
            guard oldValue !== trailingControl else { return }
            oldValue?.removeFromSuperview()
            if let trailingControl { addSubview(trailingControl) }
            needsLayout = true
        }
    }

    var title: String = "" {
        didSet {
            guard oldValue != title else { return }
            titleLabel.stringValue = title
            needsLayout = true
        }
    }

    init(title: String, scrollView: NSScrollView?, trailingControl: NSView? = nil) {
        self.targetScrollView = scrollView
        super.init(frame: .zero)
        chrome = FrostedHeaderChrome(installingIn: self)
        titleLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.alignment = .center
        titleLabel.lineBreakMode = .byTruncatingTail
        addSubview(titleLabel)
        self.title = title
        titleLabel.stringValue = title
        if let trailingControl {
            self.trailingControl = trailingControl
            addSubview(trailingControl)
        }
    }

    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        chrome.placeContactShadow(for: self, in: targetScrollView)
    }
    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        chrome.placeContactShadow(for: self, in: targetScrollView)
    }
    override func viewDidHide() { super.viewDidHide(); chrome.hideShadow() }
    override func viewDidUnhide() { super.viewDidUnhide(); chrome.placeContactShadow(for: self, in: targetScrollView) }

    override func layout() {
        super.layout()
        chrome.layout(in: self, scrollView: targetScrollView, drawHairlines: true)
        let trailingSize = trailingControl?.intrinsicContentSize ?? .zero
        let trailingWidth = trailingSize.width > 0 ? trailingSize.width : 36
        let trailingHeight = trailingSize.height > 0 ? trailingSize.height : 20
        let horizontalInset: CGFloat = 10
        if let trailingControl {
            trailingControl.frame = NSRect(
                x: max(horizontalInset, bounds.width - horizontalInset - trailingWidth),
                y: ((bounds.height - trailingHeight) / 2).rounded(),
                width: trailingWidth,
                height: trailingHeight
            )
        }
        let sideClearance = horizontalInset + trailingWidth + 8
        let titleHeight = ceil((titleLabel.font?.ascender ?? 12) - (titleLabel.font?.descender ?? -3)) + 2
        let availableWidth = max(0, bounds.width - sideClearance * 2)
        titleLabel.frame = NSRect(
            x: sideClearance,
            y: ((bounds.height - titleHeight) / 2).rounded(),
            width: availableWidth,
            height: titleHeight
        )
    }
}
#endif
