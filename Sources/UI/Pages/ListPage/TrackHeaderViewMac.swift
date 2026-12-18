#if canImport(AppKitBackend)
import AppKit
import Foundation
import MacTheme

/// Translucent table column header matching the frosted surface instead of an opaque system bar.
final class TranslucentHeaderView: NSTableHeaderView {
    var menuColumn: NSTableColumn?

    override func menu(for event: NSEvent) -> NSMenu? {
        let index = column(at: convert(event.locationInWindow, from: nil))
        menuColumn = index >= 0 ? tableView?.tableColumns[index] : nil
        return super.menu(for: event)
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        (tableView?.enclosingScrollView as? TrackScrollView)?.finishResize()
    }

    static func divider(in rect: NSRect, firstVisible: Bool) -> NSRect? {
        guard !firstVisible else { return nil }
        let height = min(rect.height, TrackTableGeometry.dividerHeight)
        return NSRect(x: rect.minX, y: rect.maxY - height, width: 1, height: height)
    }

    private final class HeaderLabelsView: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func draw(_ dirtyRect: NSRect) {
            guard let header = superview as? NSTableHeaderView, let table = header.tableView else { return }
            let count = table.tableColumns.count
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let dividerColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.12 : 0.10)
            let rule = FadedRule.header(color: dividerColor)
            let first = table.tableColumns.firstIndex { !$0.isHidden }
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            for col in 0..<count {
                let tableColumn = table.tableColumns[col]
                guard !tableColumn.isHidden else { continue }
                let rect = header.headerRect(ofColumn: col)
                guard !rect.isEmpty, rect.intersects(dirtyRect) else { continue }
                if let divider = TranslucentHeaderView.divider(in: rect, firstVisible: col == first) {
                    NSGraphicsContext.saveGraphicsState()
                    divider.clip()
                    rule?.draw(from: NSPoint(x: divider.midX, y: divider.minY),
                               to: NSPoint(x: divider.midX, y: divider.maxY), options: [])
                    NSGraphicsContext.restoreGraphicsState()
                }
                if let index = Int(tableColumn.identifier.rawValue), columns.indices.contains(index),
                   columns[index].id == "favorite" || columns[index].id == "sync" {
                    continue
                }
                let padded = rect.insetBy(dx: TrackTableGeometry.headerPadding, dy: 0)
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
#endif
