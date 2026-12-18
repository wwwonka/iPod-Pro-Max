#if canImport(AppKitBackend)
import AppKit
import Foundation
import MacTheme

/// Translucent table column header matching the frosted surface instead of an opaque system bar.
final class TranslucentHeaderView: NSTableHeaderView {
    var sectionControls: SectionControlsMac? {
        didSet {
            guard oldValue !== sectionControls else { return }
            oldValue?.removeFromSuperview()
            if let sectionControls { addSubview(sectionControls) }
            needsLayout = true
        }
    }
    private var coveredColumns: Set<Int> = []
    var menuColumn: NSTableColumn?

    override func menu(for event: NSEvent) -> NSMenu? {
        let index = column(at: convert(event.locationInWindow, from: nil))
        guard !coveredColumns.contains(index) else { return nil }
        menuColumn = index >= 0 ? tableView?.tableColumns[index] : nil
        return super.menu(for: event)
    }

    override func mouseDown(with event: NSEvent) {
        let index = column(at: convert(event.locationInWindow, from: nil))
        guard !coveredColumns.contains(index) else { return }
        super.mouseDown(with: event)
        (tableView?.enclosingScrollView as? TrackScrollView)?.finishResize()
    }

    static func divider(in rect: NSRect, firstVisible: Bool) -> NSRect? {
        guard !firstVisible else { return nil }
        let height = min(rect.height, TrackTableGeometry.dividerHeight)
        return NSRect(x: rect.minX, y: rect.maxY - height, width: 1, height: height)
    }

    private final class HeaderLabelsView: NSView {
        private var titles: [Int: NSTextField] = [:]
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func draw(_ dirtyRect: NSRect) {
            guard let header = superview as? NSTableHeaderView, let table = header.tableView else { return }
            for label in titles.values { label.isHidden = true }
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
                                      y: rect.minY + TrackTableGeometry.headerTextTop,
                                      width: max(0, padded.width),
                                      height: textHeight)
                let label = titles[col] ?? NSTextField(labelWithString: "")
                if titles[col] == nil { titles[col] = label; addSubview(label) }
                label.isHidden = false
                label.font = font
                label.textColor = .secondaryLabelColor
                label.lineBreakMode = .byTruncatingTail
                label.alignment = paragraph.alignment
                label.stringValue = tableColumn.title
                label.frame = centered
                let obscured = (header as? TranslucentHeaderView)?.coveredColumns.contains(col) == true
                let alpha: CGFloat = obscured ? 0 : 1
                if label.alphaValue != alpha {
                    NSAnimationContext.runAnimationGroup { context in
                        context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? ViewTransitionTiming.reducedFade : SectionControlsStyle.fieldOpen
                        label.animator().alphaValue = alpha
                    }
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
        if let sectionControls {
            let size = sectionControls.intrinsicContentSize
            sectionControls.frame = NSRect(x: bounds.width - SectionControlsStyle.trailingInset - size.width,
                                           y: SectionControlsStyle.inset, width: size.width, height: size.height)
        }
        coveredColumns = []
        if let controls = sectionControls, controls.isOpen || controls.counterText != nil, let tableView {
            for index in tableView.tableColumns.indices where !tableView.tableColumns[index].isHidden {
                if headerRect(ofColumn: index).intersects(controls.frame) { coveredColumns.insert(index) }
            }
        }
        labels.needsDisplay = true
    }
}
#endif
