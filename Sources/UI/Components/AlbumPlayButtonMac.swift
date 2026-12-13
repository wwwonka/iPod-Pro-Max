#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import Foundation
import iPodKit
import SwiftCrossUI

@MainActor final class AlbumPlayButton: NSVisualEffectView {
    private let tintOverlay = NSView()
    private let accentOverlay = NSView()
    private let playIcon = NSImageView()
    private let pauseIcon = NSImageView()
    private var hoverTrackingArea: NSTrackingArea?
    private var lastIconPointSize: CGFloat = 0
    private var isPlaying = false
    private var isPressed = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .hudWindow
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.masksToBounds = true

        tintOverlay.wantsLayer = true
        tintOverlay.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.24).cgColor
        accentOverlay.wantsLayer = true
        accentOverlay.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.92).cgColor
        accentOverlay.alphaValue = 0

        playIcon.image = systemSymbol("play.fill", pointSize: 13)
        playIcon.contentTintColor = .white
        playIcon.imageScaling = .scaleProportionallyUpOrDown
        playIcon.wantsLayer = true

        pauseIcon.image = systemSymbol("pause.fill", pointSize: 13)
        pauseIcon.contentTintColor = .white
        pauseIcon.imageScaling = .scaleProportionallyUpOrDown
        pauseIcon.wantsLayer = true
        pauseIcon.alphaValue = 0

        for child in [tintOverlay, accentOverlay, playIcon, pauseIcon] {
            addSubview(child)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.width / 2
        tintOverlay.frame = bounds
        accentOverlay.frame = bounds
        let iconSide = max(12, round(bounds.width * 0.44))
        if abs(iconSide - lastIconPointSize) >= 1 {
            lastIconPointSize = iconSide
            playIcon.image = systemSymbol("play.fill", pointSize: iconSide)
            pauseIcon.image = systemSymbol("pause.fill", pointSize: iconSide)
        }
        let originY = round((bounds.height - iconSide) / 2)
        let originX = round((bounds.width - iconSide) / 2)
        playIcon.frame = NSRect(x: originX + max(1, round(bounds.width * 0.03)), y: originY, width: iconSide, height: iconSide)
        pauseIcon.frame = NSRect(x: originX, y: originY, width: iconSide, height: iconSide)
        playIcon.layer?.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        playIcon.layer?.position = CGPoint(x: playIcon.frame.midX, y: playIcon.frame.midY)
        pauseIcon.layer?.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        pauseIcon.layer?.position = CGPoint(x: pauseIcon.frame.midX, y: pauseIcon.frame.midY)
        if hoverTrackingArea?.rect != bounds {
            if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
            let area = NSTrackingArea(
                rect: bounds,
                options: [.mouseEnteredAndExited, .activeAlways],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            hoverTrackingArea = area
        }
    }

    override func mouseEntered(with event: NSEvent) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.07
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            accentOverlay.animator().alphaValue = 1
        }
    }

    override func mouseExited(with event: NSEvent) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.10
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            accentOverlay.animator().alphaValue = 0
        }
    }

    func resetHover() {
        accentOverlay.alphaValue = 0
    }

    func setPressed(_ pressed: Bool) {
        guard isPressed != pressed, let layer else { return }
        isPressed = pressed
        let center = CGPoint(x: frame.midX, y: frame.midY)
        if layer.anchorPoint != CGPoint(x: 0.5, y: 0.5) {
            layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            layer.position = center
        }
        let targetScale: CGFloat = pressed ? 0.94 : 1.0
        let anim = CABasicAnimation(keyPath: "transform.scale")
        anim.fromValue = (layer.presentation()?.value(forKeyPath: "transform.scale") as? CGFloat) ?? (pressed ? 1.0 : 0.94)
        anim.toValue = targetScale
        anim.duration = pressed ? 0.07 : 0.12
        anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.transform = CATransform3DMakeScale(targetScale, targetScale, 1)
        layer.add(anim, forKey: "pressScale")
    }

    func trackMouseClick(with event: NSEvent, action: () -> Void) {
        guard let window else { return }
        setPressed(true)
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let local = convert(next.locationInWindow, from: nil)
            let inside = bounds.contains(local)
            if next.type == .leftMouseDragged {
                setPressed(inside)
            } else if next.type == .leftMouseUp {
                setPressed(false)
                if inside { action() }
                return
            }
        }
        setPressed(false)
    }

    func setPlaying(_ playing: Bool, animated: Bool) {
        guard isPlaying != playing || !animated else { return }
        isPlaying = playing
        let showView = playing ? pauseIcon : playIcon
        let hideView = playing ? playIcon : pauseIcon
        if !animated {
            showView.alphaValue = 1
            showView.layer?.transform = CATransform3DIdentity
            hideView.alphaValue = 0
            hideView.layer?.transform = CATransform3DIdentity
            return
        }
        showView.layer?.transform = CATransform3DMakeScale(0.65, 0.65, 1)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            showView.animator().alphaValue = 1
            hideView.animator().alphaValue = 0
            let grow = CABasicAnimation(keyPath: "transform.scale")
            grow.fromValue = 0.65
            grow.toValue = 1.0
            grow.duration = 0.18
            grow.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            showView.layer?.transform = CATransform3DIdentity
            showView.layer?.add(grow, forKey: "symbolReplace")
            let shrink = CABasicAnimation(keyPath: "transform.scale")
            shrink.fromValue = 1.0
            shrink.toValue = 0.65
            shrink.duration = 0.18
            shrink.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            hideView.layer?.transform = CATransform3DMakeScale(0.65, 0.65, 1)
            hideView.layer?.add(shrink, forKey: "symbolReplace")
        }
    }

    func reset() {
        isPressed = false
        isPlaying = false
        accentOverlay.alphaValue = 0
        layer?.removeAllAnimations()
        layer?.transform = CATransform3DIdentity
        playIcon.alphaValue = 1
        playIcon.layer?.transform = CATransform3DIdentity
        pauseIcon.alphaValue = 0
        pauseIcon.layer?.transform = CATransform3DIdentity
    }
}
#endif
