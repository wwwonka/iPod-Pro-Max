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
        let point = convert(event.locationInWindow, from: nil)
        guard !isInControlsRow(point) else { return }
        if let drag = TrackColumnDragMac(at: point, in: self) {
            drag.track(from: event)
            return
        }
        super.mouseDown(with: event)
        (tableView?.enclosingScrollView as? TrackScrollView)?.finishResize()
    }

    /// On the plate's lower half, along the column's leading edge.
    static func divider(in rect: NSRect, plate: CGFloat, firstVisible: Bool) -> NSRect? {
        guard !firstVisible else { return nil }
        let height = TrackTableGeometry.dividerHeight(plate: plate)
        return NSRect(x: rect.minX, y: plate - height, width: 1, height: height)
    }

    /// One column's title and leading divider, moved together while a column is dragged.
    private final class HeaderColumnView: NSView {
        let label = NSTextField(labelWithString: "")
        var hasDivider = false { didSet { if hasDivider != oldValue { needsDisplay = true } } }
        override var isFlipped: Bool { true }
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            label.textColor = .secondaryLabelColor
            label.lineBreakMode = .byTruncatingTail
            addSubview(label)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func draw(_ dirtyRect: NSRect) {
            guard let divider = TranslucentHeaderView.divider(in: bounds, plate: bounds.height, firstVisible: !hasDivider) else { return }
            divider.clip()
            FadedRule.header(color: HeaderLabelsView.ruleColor(for: self))?
                .draw(from: NSPoint(x: divider.midX, y: divider.minY), to: NSPoint(x: divider.midX, y: divider.maxY), options: [])
        }
    }

    private final class HeaderLabelsView: NSView {
        private var views: [String: HeaderColumnView] = [:]
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        static func ruleColor(for view: NSView) -> NSColor {
            NSColor.labelColor.withAlphaComponent(isDark(view) ? 0.12 : 0.10)
        }
        private static func isDark(_ view: NSView) -> Bool {
            view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        }

        func view(for id: String) -> NSView? { views[id] }

        func setLeading(_ id: String?) {
            for (key, view) in views { view.hasDivider = key != id }
        }

        func place() {
            guard let header = superview as? TranslucentHeaderView, let table = header.tableView else { return }
            let shown = table.tableColumns.enumerated().filter { !$0.element.isHidden }
            let ids = Set(shown.map(\.element.identifier.rawValue))
            for (id, view) in views where !ids.contains(id) { view.isHidden = true }
            for (index, column) in shown {
                let id = column.identifier.rawValue
                let view = views[id] ?? HeaderColumnView()
                if views[id] == nil { views[id] = view; addSubview(view) }
                let rect = header.headerRect(ofColumn: index)
                view.isHidden = rect.isEmpty
                view.frame = NSRect(x: rect.minX, y: 0, width: rect.width, height: bounds.height)
                let label = view.label
                label.isHidden = column.trackSpec?.id == "favorite" || column.trackSpec?.id == "sync"
                let font = column.headerCell.font ?? NSFont.systemFont(ofSize: 11, weight: .medium)
                label.font = font
                label.alignment = column.trackSpec?.id == "time" ? .right : .left
                label.stringValue = column.title
                label.frame = NSRect(x: TrackTableGeometry.headerPadding,
                                     y: bounds.height - TrackTableGeometry.headerHeight + TrackTableGeometry.headerTextTop,
                                     width: max(0, rect.width - TrackTableGeometry.headerPadding * 2),
                                     height: ceil(font.ascender - font.descender))
            }
            if header.columnDrag == nil { setLeading(shown.first?.element.identifier.rawValue) }
        }

        override func layout() {
            super.layout()
            place()
        }

        override func draw(_ dirtyRect: NSRect) {
            NSColor.white.withAlphaComponent(Self.isDark(self) ? 0.16 : 0.30).setFill()
            NSRect(x: 0, y: 0, width: bounds.width, height: 0.5).fill()
            Self.ruleColor(for: self).setFill()
            NSRect(x: 0, y: bounds.height - 0.5, width: bounds.width, height: 0.5).fill()
        }
    }

    /// The column drag under way, if any.
    weak var columnDrag: TrackColumnDragMac?
    func titleView(of column: NSTableColumn) -> NSView? { labels.view(for: column.identifier.rawValue) }
    /// The first column shown has no divider.
    func setLeading(_ column: NSTableColumn?) { labels.setLeading(column?.identifier.rawValue) }
    func placeTitles() { labels.place() }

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
        labels.needsLayout = true
    }
    override func layout() {
        super.layout()
        // `HeaderLabelsView` draws the top/bottom hairlines, under the column dividers.
        chrome.layout(in: self, plate: plate, scrollView: enclosingScrollView, drawHairlines: false)
        labels.frame = plate
        if let sectionControls {
            let size = sectionControls.intrinsicContentSize
            sectionControls.frame = NSRect(x: bounds.width - SectionControlsStyle.trailingInset - size.width,
                                           y: SectionControlsStyle.inset, width: size.width, height: size.height)
        }
        labels.needsDisplay = true
        labels.needsLayout = true
    }
}
#endif
