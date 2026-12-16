#if canImport(AppKitBackend)
import AppKit
import MacTheme
import QuartzCore

/// Blurred pictures of the sidebar's pages behind the rail's icons: what slides out of the sidebar
/// to the left (or comes in from there) is seen passing under the rail's glass.
@MainActor
final class RailGhost {
    private let container = CALayer()
    private let current = CALayer()
    private let incoming = CALayer()
    private(set) var isActive = false

    init() {
        container.masksToBounds = true
        for layer in [current, incoming] {
            layer.contentsGravity = .resize
            if let blur = CIFilter(name: "CIGaussianBlur") {
                // Match the toolbar reflection's own blur and strength (`ContentReflectionView`).
                blur.setValue(SidebarSwipeStyle.ghostBlurRadius, forKey: kCIInputRadiusKey)
                layer.filters = [blur]
            }
            container.addSublayer(layer)
        }
    }

    private static func picture(of view: NSView) -> CGImage? {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.cgImage
    }

    func begin(in rail: NSView, showing page: NSView) {
        rail.wantsLayer = true
        rail.layerUsesCoreImageFilters = true
        guard let host = rail.layer else { return }
        isActive = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container.removeAllAnimations()
        if container.superlayer !== host { host.insertSublayer(container, at: 0) }
        container.frame = host.bounds
        container.opacity = SidebarSwipeStyle.ghostOpacity
        current.contents = Self.picture(of: page)
        incoming.contents = nil
        CATransaction.commit()
    }

    func setIncoming(_ page: NSView?) {
        guard isActive else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        incoming.contents = page.flatMap(Self.picture)
        CATransaction.commit()
    }

    /// The pages' places for a page offset, in the rail's coordinates.
    func place(_ offset: CGFloat, direction: CGFloat, page: NSView) {
        guard isActive, let rail = container.superlayer.flatMap({ _ in MediaRailDropBridge.shared.railView }) else { return }
        let base = rail.convert(page.bounds, from: page)
        current.frame = base.offsetBy(dx: offset, dy: 0)
        incoming.isHidden = direction == 0
        incoming.frame = base.offsetBy(dx: offset + direction * base.width, dy: 0)
    }

    func detach() {
        isActive = false
        container.removeAllAnimations()
        container.removeFromSuperlayer()
        current.contents = nil
        incoming.contents = nil
    }

    func end() {
        guard isActive else { return }
        isActive = false
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = container.presentation()?.opacity ?? container.opacity
        fade.toValue = 0
        fade.duration = SidebarSwipeStyle.ghostFadeDuration
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        container.opacity = 0
        container.add(fade, forKey: "fade")
    }
}
#endif
