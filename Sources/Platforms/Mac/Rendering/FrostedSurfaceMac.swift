#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import Foundation
import iPodKit
import MediaKit
import SwiftCrossUI

/// Squares off the main view's left corners: the panel is clipped by an ancestor layer whose
/// rounding is switched to the right corners only.
struct RightCornersOnly: NSViewRepresentable {
    /// False when no sidebar sits at the panel's left: all four corners are round then.
    var squareLeft = true
    func makeNSView(context: Context) -> NSView { let view = RightCornersView(); view.squareLeft = squareLeft; return view }
    func updateNSView(_ view: NSView, context: Context) {
        guard let view = view as? RightCornersView else { return }
        view.squareLeft = squareLeft
        view.apply()
    }
}

final class RightCornersView: NSView {
    var squareLeft = true
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        apply()
        DispatchQueue.main.async { [weak self] in self?.apply() }
    }
    /// Runs whenever the panel's frame changes, which is what opening or closing the sidebar does.
    override func layout() {
        super.layout()
        apply()
    }
    /// The sidebar's real state decides: square at the left only while it sits there.
    private func sidebarIsBesidePanel() -> Bool {
        var view = superview
        while let current = view {
            if let split = current as? NSCustomSplitView { return split.isSidebarOpen && split.dividerDragEnabled }
            view = current.superview
        }
        return squareLeft
    }
    func apply() {
        let square = sidebarIsBesidePanel()
        var view = superview
        while let current = view {
            if let layer = current.layer, layer.cornerRadius == CGFloat(floatingPanelRadius) {
                let corners: CACornerMask = square
                    ? [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
                    : [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
                if layer.maskedCorners != corners { layer.maskedCorners = corners }
                return
            }
            view = current.superview
        }
    }
}

/// Stepped frosted-glass depth tiers: deeper layers become progressively darker while keeping blur.
enum GlassTier {
    /// Sidebar panel, floating one step below the un-tinted top toolbar / rail (`windowGlass`).
    case sidebar
    /// Master sub-lists (`ArtistList`, `PodcastShowList`) and list chrome above scrolling rows.
    case elevatedContent
    /// Deepest scrollable content plane (`TrackTable`, `AlbumBrowser`, `ArtistDetail`, `AlbumPage`).
    case content
}

enum GlassDepth {
    static func tintAlpha(for tier: GlassTier, dark: Bool) -> CGFloat {
        switch (tier, dark) {
        case (.sidebar, true): return 0.18
        case (.sidebar, false): return 0.06
        // Halfway between sidebar and content, so the three planes step down like a staircase.
        case (.elevatedContent, _): return (tintAlpha(for: .sidebar, dark: dark) + tintAlpha(for: .content, dark: dark)) / 2
        case (.content, true): return 0.46
        case (.content, false): return 0.15
        }
    }

    static func tintColor(for tier: GlassTier) -> NSColor {
        NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor.black.withAlphaComponent(tintAlpha(for: tier, dark: dark))
        }
    }
}

final class FrostedSurface: NSView {
    private let glass = NSVisualEffectView()
    private let tint = NSBox()
    private let tintMask = CAShapeLayer()
    private let leftRounded: Bool
    private let tier: GlassTier
    init(tier: GlassTier = .content, leftRounded: Bool = false) {
        self.tier = tier
        self.leftRounded = leftRounded
        super.init(frame: .zero)
        if leftRounded {
            // A mask image, not the layer's corners: those would switch the blur off.
            glass.maskImage = SidebarGlassView.leftRoundedMask(radius: CGFloat(floatingPanelRadius))
            tint.wantsLayer = true
            tint.layer?.mask = tintMask
        }
        commonInit()
    }
    override init(frame: NSRect) {
        tier = .content
        leftRounded = false
        super.init(frame: frame)
        commonInit()
    }
    private func commonInit() {
        glass.material = .underWindowBackground
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.autoresizingMask = [.width, .height]
        addSubview(glass)
        tint.boxType = .custom
        tint.borderWidth = 0
        tint.fillColor = GlassDepth.tintColor(for: tier)
        tint.autoresizingMask = [.width, .height]
        addSubview(tint)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        glass.frame = bounds
        tint.frame = bounds
        if leftRounded {
            let r = CGFloat(floatingPanelRadius)
            // Only when the size changed: this runs on every frame of a live resize.
            guard tintMask.frame.size != bounds.size else { return }
            CATransaction.begin(); CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            tintMask.frame = bounds
            tintMask.path = CGPath(roundedRect: CGRect(x: 0, y: 0, width: bounds.width + 2 * r, height: bounds.height),
                                   cornerWidth: r, cornerHeight: r, transform: nil)
        }
    }

}

struct DevicePageBackground: NSViewRepresentable {
    /// Exposes the one window-level glass shared with the rail and title toolbar.
    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {}
}
#endif
