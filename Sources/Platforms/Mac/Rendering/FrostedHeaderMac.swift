#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import Foundation
import MacTheme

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

    /// `plate` is the part of the host that is drawn, when not all of it.
    func layout(in host: NSView, plate: NSRect? = nil, scrollView: NSScrollView?, drawHairlines: Bool) {
        let plate = plate ?? host.bounds
        glass.frame = plate
        tint.frame = plate
        hairlines.isHidden = !drawHairlines
        if drawHairlines {
            hairlines.frame = plate
            hairlines.needsDisplay = true
        }
        placeContactShadow(for: host, plate: plate, in: scrollView)
    }

    func hideShadow() {
        contactShadow.isHidden = true
    }

    func placeContactShadow(for host: NSView, plate: NSRect? = nil, in scroll: NSScrollView?) {
        guard host.window != nil, let scroll else {
            contactShadow.removeFromSuperview()
            return
        }
        if contactShadow.superview !== scroll {
            contactShadow.removeFromSuperview()
            contactShadow.wantsLayer = true
            scroll.addSubview(contactShadow, positioned: .above, relativeTo: nil)
        }
        let headerRect = host.convert(plate ?? host.bounds, to: scroll)
        let content = scroll.contentView.frame
        let height: CGFloat = 8
        let y = scroll.isFlipped ? headerRect.maxY : headerRect.minY - height
        let rect = NSRect(x: content.minX, y: y, width: content.width, height: height)
        if contactShadow.frame != rect { contactShadow.frame = rect }
        contactShadow.isHidden = host.isHiddenOrHasHiddenAncestor || host.bounds.height <= 0
    }
}

/// Frosted sub-toolbar bar for grid/collection pages (e.g. Albums) with a trailing control.
@MainActor
final class TranslucentPageHeaderBar: NSView {
    static let height = SectionControlsStyle.bandHeight

    private var chrome: FrostedHeaderChrome!
    private weak var targetScrollView: NSScrollView?
    var trailingControl: NSView? {
        didSet {
            guard oldValue !== trailingControl else { return }
            oldValue?.removeFromSuperview()
            if let trailingControl { addSubview(trailingControl) }
            needsLayout = true
        }
    }

    /// Leading control (the Back chevron), at the bar's left edge.
    var leadingControl: NSView? {
        didSet {
            guard oldValue !== leadingControl else { return }
            oldValue?.removeFromSuperview()
            if let leadingControl { addSubview(leadingControl) }
            needsLayout = true
        }
    }

    init(scrollView: NSScrollView?, trailingControl: NSView? = nil) {
        self.targetScrollView = scrollView
        super.init(frame: .zero)
        chrome = FrostedHeaderChrome(installingIn: self)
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
        let horizontalInset = AlbumGridStyle.headerTrailingInset
        if let leadingControl {
            // The loupe's mirror image (see `SectionControlsStyle.backX`), on the same centre line.
            let size = leadingControl.intrinsicContentSize
            leadingControl.frame = NSRect(x: SectionControlsStyle.backX(trailingGap: horizontalInset),
                                          y: SectionControlsStyle.inset + (trailingHeight - size.height) / 2,
                                          width: size.width, height: size.height)
        }
        if let trailingControl {
            // The control's width varies (a counter, an open field): its right edge stays put.
            let width = min(trailingWidth, max(0, bounds.width - horizontalInset * 2))
            trailingControl.frame = NSRect(
                x: max(horizontalInset, bounds.width - horizontalInset - width),
                y: SectionControlsStyle.inset,
                width: width,
                height: trailingHeight
            )
        }
    }
}
#endif
