#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import Foundation
import iPodKit
import SwiftCrossUI

extension MacChrome {
    func beginOpaqueFullScreenExit(on window: NSWindow) {
        guard self.window === window, let content = window.contentView else { return }
        opaqueExitGeneration += 1
        attachWindowGlass()
        let backdrop = opaqueExitBackdrop ?? OpaqueExitBackdropView()
        opaqueExitBackdrop = backdrop
        backdrop.frame = content.bounds
        backdrop.autoresizingMask = [.width, .height]
        backdrop.alphaValue = 1
        if backdrop.superview !== content {
            content.addSubview(backdrop, positioned: .above, relativeTo: windowGlass)
        }
        windowGlass.isHidden = true
    }

    func fadeInWindowTransparencyAfterFullScreenExit(on window: NSWindow) {
        guard self.window === window else { return }
        windowGlass.isHidden = false
        guard let backdrop = opaqueExitBackdrop else { return }
        opaqueExitGeneration += 1
        let generation = opaqueExitGeneration
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            backdrop.removeFromSuperview()
            opaqueExitBackdrop = nil
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.25
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            backdrop.animator().alphaValue = 0
        }, completionHandler: { [weak self, weak backdrop] in
            MainActor.assumeIsolated {
                guard let self, self.opaqueExitGeneration == generation else { return }
                backdrop?.removeFromSuperview()
                if self.opaqueExitBackdrop === backdrop { self.opaqueExitBackdrop = nil }
            }
        })
    }

    func cancelOpaqueExitTransition() {
        opaqueExitGeneration += 1
        opaqueExitBackdrop?.removeFromSuperview()
        opaqueExitBackdrop = nil
        windowGlass.isHidden = false
    }

    @MainActor
    final class TrafficLightDelayOverlay: NSView {
        weak var targetButton: NSButton?
        override var acceptsFirstResponder: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func shouldDelayWindowOrdering(for event: NSEvent) -> Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard bounds.contains(point),
                  let button = targetButton, button.isEnabled, !button.isHidden,
                  let window, (!NSApp.isActive || !window.isKeyWindow),
                  NSApp.currentEvent?.type == .leftMouseDown else { return nil }
            return self
        }
        override func mouseDown(with event: NSEvent) {
            guard let button = targetButton else { return }
            NSApp.preventWindowOrdering()
            func updatePress(for current: NSEvent) {
                let point = convert(current.locationInWindow, from: nil)
                button.highlight(bounds.contains(point))
            }
            updatePress(for: event)
            while let next = NSApp.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: .distantFuture, inMode: .eventTracking, dequeue: true) {
                if next.type == .leftMouseDragged {
                    updatePress(for: next)
                } else {
                    let inside = bounds.contains(convert(next.locationInWindow, from: nil))
                    button.highlight(false)
                    if inside { _ = button.sendAction(button.action, to: button.target) }
                    break
                }
            }
        }
    }

    func windowControl(_ type: NSWindow.ButtonType) -> NSButton? {
        let types: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        guard let index = types.firstIndex(of: type), hostedTrafficLights.indices.contains(index) else { return nil }
        return hostedTrafficLights[index]
    }
    @objc private func closePrimaryWindow() { window?.performClose(nil) }
    @objc private func minimizePrimaryWindow() { window?.performMiniaturize(nil) }

    @objc private func zoomPrimaryWindow() {
        guard let window, !fullScreenEntryPending else { return }
        if NSEvent.modifierFlags.contains(.option) { window.performZoom(nil) }
        else if window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
        else if window.isVisible {
            // Keep the lights visible up to willEnterFullScreen, then fade and slide during zoom-in.
            fullScreenEntryPending = true
            window.toggleFullScreen(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.fullScreenEntryPending = false }
        }
    }
    var fullScreenRevealHost: NSWindow? { suppressedTitlebar?.host }

    /// Success and failure callbacks share the same final-state reconciliation.
    func reconcilePlayerPresentation(in window: NSWindow, fullScreen: Bool) {
        guard self.window === window else { return }
        settleFullScreenPresentation?(fullScreen)
    }
    var revealedFullScreenZoomButton: NSButton? { hostedTrafficLights.count == 3 ? hostedTrafficLights[2] : nil }

    /// True once the controls have been asked to fade out; the fade only starts
    /// after full-screen entry completes.
    var hidesFullScreenTrafficLights: Bool { hidingTrafficLights }

    var fullScreenTrafficLightsVisible: Bool {
        guard player.fullScreenLayout, !hidingTrafficLights, hostedTrafficLights.count == 3, let header = playerHeader else { return false }
        return hostedTrafficLights.allSatisfy { !$0.isHidden && abs($0.frame.midY - (header.bounds.height - 22)) < 0.5 }
    }

    private func updateFullScreenTrafficLights() {
        guard player.fullScreenLayout else { return }
        let visible = nativeTitlebarRevealed || holdingTrafficLightReveal
        hidingTrafficLights = !visible
        player.setTrafficLightsRevealed(visible)
        relayoutTitleArea?()
    }

    @objc func mouseEntered(with event: NSEvent) {
        // The header can reveal its controls even on systems with no
        // auxiliary title surface; menu-bar reveal is an additional source.
        holdingTrafficLightReveal = player.fullScreenLayout
        updateFullScreenTrafficLights()
    }
    @objc func mouseExited(with event: NSEvent) { holdingTrafficLightReveal = false; updateFullScreenTrafficLights() }
    var playerUsesFullScreenSpacing: Bool { player.fullScreenLayout && player.transportLeadingSpace == 0 && player.transport.frame.minX == (player.trafficLightsRevealed ? 82 : CGFloat(mediaRailWidth) + 8) }

    private func observeNativeButtonFrames(_ views: [NSView], onChange: @escaping () -> Void) {
        guard views.map(ObjectIdentifier.init) != observedNativeButtonViews.map(ObjectIdentifier.init) else { return }
        nativeButtonFrameObservers.forEach(NotificationCenter.default.removeObserver)
        nativeButtonFrameObservers.removeAll(); observedNativeButtonViews = views
        for view in views {
            view.postsFrameChangedNotifications = true
            view.postsBoundsChangedNotifications = true
            for name in [NSView.frameDidChangeNotification, NSView.boundsDidChangeNotification] {
                nativeButtonFrameObservers.append(NotificationCenter.default.addObserver(forName: name, object: view, queue: .main) { _ in
                    MainActor.assumeIsolated { onChange() }
                })
            }
        }
    }

    private func suppressFullScreenTitlebar(_ container: NSView?, in primary: NSWindow) {
        guard suppressedTitlebar == nil else { return }
        // AppKit may clone the titlebar during the style transition; the original
        // buttons then no longer lead to the reveal host. Restrict the fallback
        // to this process's native titlebar on the primary window's screen.
        let originalHost = container?.window
        // Match the thin surface at the primary window's top edge using
        // public geometry, never an AppKit implementation class name. If
        // ambiguous, preserve the other windows rather than hiding one.
        let candidates = NSApp.windows.filter {
            $0 !== primary && $0.screen === primary.screen &&
            abs($0.frame.minX - primary.frame.minX) < 2 && abs($0.frame.width - primary.frame.width) < 2 &&
            abs($0.frame.maxY - primary.frame.maxY) < 2 && $0.frame.height > 0 && $0.frame.height <= CGFloat(titleBarHeight) * 2
        }
        let knownHost = originalHost !== primary ? originalHost : nil
        let host = knownHost ?? (candidates.count == 1 ? candidates.first : nil)
        guard let host, host !== primary, let content = host.contentView else { return }
        // AppKit retains this host for menu-bar hover even without NSToolbar.
        // Its resting alpha is irrelevant: keep the host transparent and non-interactive
        // even when AppKit animates it to alpha 1 during reveal.
        suppressedTitlebar = (host, content, content.isHidden, host.isOpaque, host.backgroundColor, host.ignoresMouseEvents)
        titlebarSuppressionObservations = [
            content.observe(\.isHidden, options: [.new]) { [weak self] view, _ in
                MainActor.assumeIsolated { if self?.suppressedTitlebar != nil && !view.isHidden { view.isHidden = true } }
            },
            host.observe(\.alphaValue, options: [.new]) { [weak self] window, _ in
                MainActor.assumeIsolated {
                    self?.nativeTitlebarRevealed = window.alphaValue > 0.05
                    self?.updateFullScreenTrafficLights()
                }
            },
            host.observe(\.ignoresMouseEvents, options: [.new]) { [weak self] window, _ in
                MainActor.assumeIsolated { if self?.suppressedTitlebar != nil && !window.ignoresMouseEvents { window.ignoresMouseEvents = true } }
            }
        ]
        nativeTitlebarRevealed = host.alphaValue > 0.05
        content.isHidden = true
        host.isOpaque = false; host.backgroundColor = .clear; host.ignoresMouseEvents = true
    }

    private func restoreFullScreenTitlebar() {
        guard let saved = suppressedTitlebar else { return }
        suppressedTitlebar = nil
        if window?.styleMask.contains(.fullScreen) != true { saved.host.orderOut(nil) }
        titlebarSuppressionObservations.removeAll()
        saved.content.isHidden = saved.hidden
        saved.host.isOpaque = saved.opaque; saved.host.backgroundColor = saved.color
        saved.host.ignoresMouseEvents = saved.ignoresMouse
    }

    func scheduleTitleAreaRelayout() {
        guard !titleAreaRelayoutPending else { return }
        titleAreaRelayoutPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.titleAreaRelayoutPending = false
            self.relayoutTitleArea?()
        }
    }

    /// Keep actual AppKit window buttons in the same stable row as playback.
    /// Native titlebar containers are resized/replaced during full-screen transitions;
    /// the content header has its final height from the first animation frame.
    func keepTrafficLightsCentered(in window: NSWindow) {
        let originalContainer = window.standardWindowButton(.closeButton)?.superview?.superview
        var centering = false
        var enteringFullScreen = false
        var snapEnteringAfter = false
        var exitingFullScreen = false
        var lastHidden = false
        func center() {
            guard !centering else { self.scheduleTitleAreaRelayout(); return }; centering = true; defer { centering = false }
            guard let header = self.playerHeader else { return }
            let types: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
            // Separate standard AppKit controls from the titlebar-owned
            // instances: AppKit animates the latter during menu-bar reveal.
            if self.hostedTrafficLights.isEmpty {
                let actions = [#selector(self.closePrimaryWindow), #selector(self.minimizePrimaryWindow), #selector(self.zoomPrimaryWindow)]
                for (index, type) in types.enumerated() {
                    guard let button = NSWindow.standardWindowButton(type, for: window.styleMask) else { continue }
                    button.target = self; button.action = actions[index]
                    button.wantsLayer = true
                    self.hostedTrafficLights.append(button)
                    if index < 2 {
                        let overlay = TrafficLightDelayOverlay(frame: button.frame)
                        overlay.targetButton = button
                        self.trafficLightOverlays.append(overlay)
                    }
                }
            }
            for type in types { window.standardWindowButton(type)?.isHidden = true }
            self.observeNativeButtonFrames(self.hostedTrafficLights, onChange: center)
            header.trafficLights = self.hostedTrafficLights
            let visibilityChanged = lastHidden != self.hidingTrafficLights
            for (index, button) in self.hostedTrafficLights.enumerated() {
                if button.superview !== header { button.removeFromSuperview(); header.addSubview(button) }
                button.autoresizingMask = []
                let opacity: CGFloat = self.hidingTrafficLights ? 0 : 1
                if visibilityChanged {
                    if snapEnteringAfter || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                        button.alphaValue = opacity
                        if self.hidingTrafficLights { button.isHidden = true }
                    } else {
                        NSAnimationContext.runAnimationGroup { context in
                            context.duration = 0.16
                            button.animator().alphaValue = opacity
                        }
                    }
                }
                if !self.hidingTrafficLights { button.isHidden = false }
                button.isEnabled = index != 1 || !self.player.fullScreenLayout
                // AppKit may change the zoom button's frame/bounds during
                // reveal. Center its actual frame, then reconcile after any
                // nested notification rather than losing that update.
                let origin = NSPoint(x: 20 + CGFloat(index) * 18 - button.frame.width / 2,
                                     y: header.bounds.height - 22 - button.frame.height / 2)
                if button.frame.origin != origin { button.setFrameOrigin(origin) }
                if index < self.trafficLightOverlays.count {
                    let overlay = self.trafficLightOverlays[index]
                    if overlay.superview !== header {
                        overlay.removeFromSuperview()
                        header.addSubview(overlay, positioned: .above, relativeTo: button)
                    }
                    if overlay.frame != button.frame { overlay.frame = button.frame }
                    overlay.isHidden = button.isHidden || self.hidingTrafficLights
                }
                if exitingFullScreen && !button.isHiddenOrHasHiddenAncestor {
                    self.exitButtonLayoutSamples += 1
                    if button.visibleRect.height < button.bounds.height - 0.5 { self.exitButtonClippedSamples += 1 }
                }
            }
            if !self.hidingTrafficLights, let first = self.hostedTrafficLights.first, let last = self.hostedTrafficLights.last {
                header.trafficLightsGroupRect = first.frame.union(last.frame)
            } else {
                header.trafficLightsGroupRect = .zero
            }
            if lastHidden != self.hidingTrafficLights {
                lastHidden = self.hidingTrafficLights
                self.trafficLightHideWork?.cancel()
                if lastHidden && !snapEnteringAfter {
                    let work = DispatchWorkItem { [weak self] in
                        guard let self, self.hidingTrafficLights else { return }
                        self.hostedTrafficLights.forEach { $0.isHidden = true }
                    }
                    self.trafficLightHideWork = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.20, execute: work)
                }
            }
            self.layoutPlayerHeader()
        }
        trafficLightObservers.append(NotificationCenter.default.addObserver(forName: NSWindow.willEnterFullScreenNotification, object: window, queue: .main) { _ in
            MainActor.assumeIsolated {
                self.cancelOpaqueExitTransition()
                enteringFullScreen = true
                self.nativeTitlebarRevealed = false
                self.holdingTrafficLightReveal = false
                self.hidingTrafficLights = false
                center()
            }
        })
        trafficLightObservers.append(NotificationCenter.default.addObserver(forName: NSWindow.willExitFullScreenNotification, object: window, queue: .main) { _ in
            MainActor.assumeIsolated {
                enteringFullScreen = false
                exitingFullScreen = true; self.hidingTrafficLights = false; self.holdingTrafficLightReveal = false
                self.exitButtonLayoutSamples = 0; self.exitButtonClippedSamples = 0
                self.player.setFullScreenLayout(false, animated: false)
                center()
            }
        })
        func settle(fullScreen: Bool) {
            enteringFullScreen = false
            exitingFullScreen = false
            self.holdingTrafficLightReveal = false
            self.player.setFullScreenLayout(fullScreen, animated: fullScreen)
            if fullScreen {
                self.suppressFullScreenTitlebar(originalContainer, in: window)
                self.updateFullScreenTrafficLights()
            } else {
                self.hidingTrafficLights = false
                self.nativeTitlebarRevealed = false
                self.restoreFullScreenTitlebar()
            }
            center()
        }
        settleFullScreenPresentation = { settle(fullScreen: $0) }
        for name in [NSWindow.didResizeNotification, NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification, NSWindow.didBecomeKeyNotification] {
            trafficLightObservers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { _ in
                MainActor.assumeIsolated {
                    if name == NSWindow.didEnterFullScreenNotification { settle(fullScreen: true) }
                    else if name == NSWindow.didExitFullScreenNotification {
                        settle(fullScreen: false)
                        DispatchQueue.main.async { center() }
                    } else if name == NSWindow.didResizeNotification && enteringFullScreen,
                              let screen = window.screen, window.frame.width >= screen.frame.width - 2 {
                        // AppKit has just resized the window to full-screen size to capture
                        // the destination snapshot: apply the final fullscreen state now so
                        // macOS's native Space zoom crossfades lights & spacing cleanly.
                        enteringFullScreen = false
                        snapEnteringAfter = true
                        self.hidingTrafficLights = true
                        self.player.setFullScreenLayout(true, animated: false)
                        center()
                        snapEnteringAfter = false
                    } else { center() }
                }
            })
        }
        relayoutTitleArea = center
        center()
        DispatchQueue.main.async { center() }
    }
}
#endif
