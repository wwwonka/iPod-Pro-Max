#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import Foundation
import SwiftCrossUI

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
