#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import Foundation
import iPodKit
import SwiftCrossUI

extension MacChrome {
    /// The page beside the sidebar.
    private func contentColumns() -> [NSView] {
        guard let split = nativeSplit() else { return [] }
        return Array(split.subviews.dropFirst())
    }

    private func sink(_ view: NSView, _ depth: CGFloat) {
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        let scale = 1 - 0.035 * depth
        let c = CGPoint(x: layer.bounds.midX, y: layer.bounds.midY)
        var t = CATransform3DMakeTranslation(c.x, c.y, 0)
        t = CATransform3DScale(t, scale, scale, 1)
        t = CATransform3DTranslate(t, -c.x, -c.y, 0)
        layer.sublayerTransform = t
    }

    func previewFrameFill(_ amount: CGFloat) {
        if !previewing, amount > 0 {
            previewing = true
            containerMask?.handOffDivider(true)
            chromeRelief.pagePicture.isHidden = chromeRelief.pagePicture.contents == nil
        }
        containerMask?.setFill(amount, animated: false)
        if let column = sidebarColumn() { column.alphaValue = 1 - amount }
        let depth = min(1, amount / sinkShare)
        containerMask?.fadeDivider(1 - depth)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for view in contentColumns() {
            view.layer?.removeAnimation(forKey: "sink")
            sink(view, depth)
            view.alphaValue = 1 - depth
        }
        CATransaction.commit()
    }

    func settleFrameFill(_ filled: Bool) {
        if !filled { captureDevicePage() }
        frameFilled = filled
        containerMask?.setFill(filled ? 1 : 0, animated: true)
        let content = contentColumns()
        let wasPreviewing = previewing
        previewing = false
        // The page settles where it is going: gone (then swapped), or back in place.
        if wasPreviewing {
            for view in content {
                guard let layer = view.layer else { continue }
                let from = (layer.presentation() ?? layer).sublayerTransform
                sink(view, filled ? 1 : 0)
                let settle = CABasicAnimation(keyPath: "sublayerTransform")
                settle.fromValue = from; settle.toValue = layer.sublayerTransform
                settle.duration = 0.25
                settle.timingFunction = CAMediaTimingFunction(name: .easeOut)
                layer.add(settle, forKey: "sink")
            }
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.25
            if let column = sidebarColumn() {
                if filled { if !column.isHidden { column.animator().alphaValue = 0 } }
                else { column.animator().alphaValue = 1 }
            }
            if wasPreviewing { for view in content { view.animator().alphaValue = filled ? 0 : 1 } }
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.frameFilled == filled, !self.previewing else { return }
                if wasPreviewing {
                    // The page swaps while hidden, then shows through opacity, in place.
                    for view in self.contentColumns() {
                        view.layer?.removeAnimation(forKey: "sink")
                        view.layer?.sublayerTransform = CATransform3DIdentity
                        if filled { view.alphaValue = 0 }
                    }
                }
                self.containerMask?.handOffDivider(false)
                if !filled { self.chromeRelief.pagePicture.isHidden = true }
            }
        })
        DispatchQueue.main.async { ContentReflectionView.refreshToolbarMask() }
        // Shown by a click or at launch: its picture is taken once it has settled.
        if filled, !wasPreviewing {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.captureDevicePage() }
        }
    }

    /// The iPod page is in place under the filled frame: it fades in over its picture.
    func revealFilledPage() {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.2
            for view in contentColumns() { view.animator().alphaValue = 1 }
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                self?.chromeRelief.pagePicture.isHidden = true
                self?.captureDevicePage()
            }
        })
    }

    /// Keeps a picture of the iPod page as it is now, for the next swipe toward it.
    func captureDevicePage() {
        guard frameFilled, let split = nativeSplit(), let column = contentColumns().first,
              !column.isHidden, column.alphaValue == 1 else { return }
        let rect = column.frame
        guard rect.width > 0, rect.height > 0, let rep = split.bitmapImageRepForCachingDisplay(in: rect) else { return }
        split.cacheDisplay(in: rect, to: rep)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        chromeRelief.pagePicture.contents = rep.cgImage
        chromeRelief.pagePicture.contentsScale = split.window?.backingScaleFactor ?? 2
        chromeRelief.pagePicture.frame = chromeRelief.convert(rect, from: split)
        CATransaction.commit()
    }
}
#endif
