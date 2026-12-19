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
            let height = sectionControls == nil ? TrackTableGeometry.headerHeight : TrackTableGeometry.controlsHeaderHeight
            resize(to: height + TrackTableGeometry.underHeader)
            needsLayout = true
        }
    }

    /// A list at its top stays at its top, below the new height.
    private func resize(to height: CGFloat) {
        guard frame.height != height else { return }
        let table = tableView
        let scroll = table?.enclosingScrollView
        let wasAtTop = scroll.map { $0.contentView.bounds.minY <= -$0.contentView.contentInsets.top + 0.5 } ?? false
        setFrameSize(NSSize(width: frame.width, height: height))
        guard let table, let scroll else { return }
        // Set again, or the scroll view keeps the old height in its insets until a later layout.
        table.headerView = nil
        table.headerView = self
        scroll.tile()
        guard wasAtTop else { return }
        scroll.contentView.scroll(to: NSPoint(x: scroll.contentView.bounds.minX, y: -scroll.contentView.contentInsets.top))
        scroll.reflectScrolledClipView(scroll.contentView)
    }
    var menuColumn: NSTableColumn?

    /// What is drawn as the header: the frame without the space under it.
    private var plate: NSRect {
        NSRect(x: 0, y: 0, width: bounds.width, height: max(0, bounds.height - TrackTableGeometry.underHeader))
    }

    /// The row above the titles neither sorts nor resizes the columns under it.
    private func isInControlsRow(_ point: NSPoint) -> Bool {
        sectionControls != nil && point.y < SectionControlsStyle.inset + SectionControlsStyle.height
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        guard !isInControlsRow(point) else { return nil }
        let index = column(at: point)
        menuColumn = index >= 0 ? tableView?.tableColumns[index] : nil
        return super.menu(for: event)
    }

    override func mouseDown(with event: NSEvent) {
        guard !isInControlsRow(convert(event.locationInWindow, from: nil)) else { return }
        super.mouseDown(with: event)
        (tableView?.enclosingScrollView as? TrackScrollView)?.finishResize()
    }

    /// On the plate's lower half, along the column's leading edge.
    static func divider(in rect: NSRect, plate: CGFloat, firstVisible: Bool) -> NSRect? {
        guard !firstVisible else { return nil }
        let height = TrackTableGeometry.dividerHeight(plate: plate)
        return NSRect(x: rect.minX, y: plate - height, width: 1, height: height)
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
                if let divider = TranslucentHeaderView.divider(in: rect, plate: bounds.height, firstVisible: col == first) {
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
                                      y: bounds.height - TrackTableGeometry.headerHeight + TrackTableGeometry.headerTextTop,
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
        chrome.placeContactShadow(for: self, plate: plate, in: enclosingScrollView)
    }
    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        chrome.placeContactShadow(for: self, plate: plate, in: enclosingScrollView)
    }
    override func viewDidHide() { super.viewDidHide(); chrome.hideShadow() }
    override func viewDidUnhide() { super.viewDidUnhide(); chrome.placeContactShadow(for: self, plate: plate, in: enclosingScrollView) }
    override func setNeedsDisplay(_ invalidRect: NSRect) {
        super.setNeedsDisplay(invalidRect)
        labels.needsDisplay = true
    }
    override func layout() {
        super.layout()
        // `HeaderLabelsView` draws the top/bottom hairlines together with column dividers.
        chrome.layout(in: self, plate: plate, scrollView: enclosingScrollView, drawHairlines: false)
        labels.frame = plate
        if let sectionControls {
            let size = sectionControls.intrinsicContentSize
            sectionControls.frame = NSRect(x: bounds.width - SectionControlsStyle.trailingInset - size.width,
                                           y: SectionControlsStyle.inset, width: size.width, height: size.height)
        }
        labels.needsDisplay = true
    }
}
#endif
