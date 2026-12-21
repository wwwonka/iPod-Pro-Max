import AppLogic
#if APP_CHECKS
#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import Foundation

extension MacChrome {
    func checkPlayerToolbarLayout() async {
        guard let window else { preconditionFailure("Player layout check requires a window") }
        // Standalone checks run before library loading. Let the launch timeout grow the window
        // and lift its input-blocking veil before checking the controls underneath it.
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        while MacLaunchTransition.shared.isRunning && ProcessInfo.processInfo.systemUptime < deadline {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        precondition(!MacLaunchTransition.shared.isRunning, "Launch must finish before testing toolbar clicks")
        try? await Task.sleep(nanoseconds: 500_000_000) // The veil fades after window growth ends.
        TransportSymbolView.checkTransportAlignment()
        player.checkVolumeSlider()
        precondition(window.level == .normal, "Main window must remain a standard Mission Control window")
        let original = window.frame
        var measurements: [Double] = []
        for width in [820.0, 1000, 1240, 1600, 1240, 1000, 820, 1240] {
            let started = ProcessInfo.processInfo.systemUptime
            var frame = window.frame; frame.size.width = width
            window.setFrame(frame, display: false)
            player.updateWidth()
            window.contentView?.superview?.layoutSubtreeIfNeeded()
            player.updateWidth()
            window.contentView?.superview?.layoutSubtreeIfNeeded()
            relayoutTitleArea?()
            layoutPlayerHeader()
            if let root = window.contentView?.superview, let close = windowControl(.closeButton) {
                let y = close.convert(NSPoint(x: close.bounds.midX, y: close.bounds.midY), to: root).y
                for (index, type) in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].enumerated() {
                    guard let button = windowControl(type) else { preconditionFailure("Native window control missing") }
                    let center = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: root)
                    precondition(abs(center.x - (20 + CGFloat(index) * 18)) <= 0.5 && abs(root.bounds.height - center.y - 22) <= 0.5, "Traffic lights retain the reference offsets")
                }
                let controls: [NSView] = player.transport.subviews + player.volumeView.subviews + [queueButton]
                for control in controls where !control.isHidden && control.window != nil {
                    let actual = control.convert(NSPoint(x: control.bounds.midX, y: control.bounds.midY), to: root).y
                    precondition(abs(actual - y) <= 0.5, "Toolbar control must align with traffic lights: \(control), \(actual) vs \(y), parent frame \(String(describing: control.superview?.frame)), bounds \(String(describing: control.superview?.bounds)), control \(control.frame)")
                }
            }
            if let root = window.contentView?.superview {
                let leftGap = player.nextToVolumeGap(in: root)
                let reference = player.trafficToBackGap(in: root)
                log(String(format: "Toolbar spacing %.0f pt: next/volume %.2f, traffic lights/back %.2f", width, leftGap, reference))
                precondition(abs(leftGap - reference - 3) <= 1, "Next/volume margin adds 3 pt to traffic lights/back: volume=\(player.volumeView.frame), children=\(player.volumeView.subviews.map { $0.frame }), LCD=\(player.lcd.frame)")
            }
            precondition((player.volumeSliderWidth == 0 || (44...ToolbarPlayerMac.maximumVolumeSliderWidth).contains(player.volumeSliderWidth)), "Volume shrinks within its usable range")
            precondition(player.volumeView.frame.maxX + 12 <= player.route.frame.minX + 0.5, "Adaptive volume clears AirPlay")
            precondition(player.lcd.frame.maxX + 47 <= (playerHeader?.bounds.width ?? 0) - player.trailingControlsWidth + 0.5, "Adaptive LCD clears search and queue")
            log(String(format: "Adaptive volume %.0f pt: slider %.2f pt", width, player.volumeSliderWidth))
            precondition(player.route.bounds.size == NSSize(width: 39, height: 26) && abs(player.route.frame.maxX + 8 - player.lcd.frame.minX) < 0.1, "AirPlay mirrors Queue outside the LCD")
            precondition(window.toolbar == nil && player.lcd.window === window, "Player stays in the content window without NSToolbar")
            if let root = window.contentView?.superview {
                for control in player.transport.subviews + [queueButton] {
                    let point = control.convert(NSPoint(x: control.bounds.midX, y: control.bounds.midY), to: root)
                    let hit = root.hitTest(point)
                    precondition(hit === control || hit?.isDescendant(of: control) == true, "Native title area must not intercept player clicks: \(String(describing: hit))")
                }
            }
            measurements.append((ProcessInfo.processInfo.systemUptime - started) * 1000)
            precondition(abs(player.transportLeadingSpace - min(8, max(0, (width - 900) / 340 * 8))) < 0.1)
            precondition(queueButton.bounds.size == NSSize(width: 39, height: 26), "Queue matches native toolbar plate")
            precondition(abs(player.lcd.frame.maxY - (player.lcd.superview?.bounds.height ?? 0)) < 0.5, "LCD stays anchored at the top")
            precondition(player.lcd.frame.width >= 280 && player.lcd.frame.width <= 460)
            precondition(abs(player.lcd.frame.minY - 3) < 0.5, "LCD must retain its bottom clearance")
        }
        window.setFrame(original, display: false); player.updateWidth(); layoutPlayerHeader()
        if let zoom = windowControl(.zoomButton) {
            let expected = zoom.frame
            zoom.setFrameOrigin(NSPoint(x: expected.minX, y: expected.minY - 4))
            playerHeader?.layoutSubtreeIfNeeded()
            precondition(abs(zoom.frame.midY - expected.midY) < 0.1, "Native zoom-button drift is reconciled on frame notifications")
        }
        if let nativeZoom = window.standardWindowButton(.zoomButton), let zoom = windowControl(.zoomButton) {
            precondition(nativeZoom !== zoom && nativeZoom.isHidden, "Header controls must be independent of the titlebar-owned instances")
            let expected = zoom.frame, original = nativeZoom.frame
            nativeZoom.setFrameOrigin(NSPoint(x: original.minX, y: original.minY - 5))
            precondition(zoom.frame == expected, "Native titlebar updates cannot move the visible green button")
            nativeZoom.frame = original
        }
        player.setFullScreenLayout(true)
        precondition(playerUsesFullScreenSpacing, "Full screen removes the window-button clearance")
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            precondition(player.transport.layer?.animation(forKey: "fullScreenSpacing")?.duration == 0.25, "Spacing uses a bounded native animation")
            precondition(player.volumeView.layer?.animation(forKey: "fullScreenSpacing")?.duration == 0.25, "Volume follows the same bounded transition")
        }
        player.setFullScreenLayout(false)
        precondition(player.transport.frame.minX == 74 && !player.fullScreenLayout, "Leaving full screen restores window-button clearance")
        // Exercise the shared final-state reconciler used by both failure callbacks.
        hidingTrafficLights = true; player.setFullScreenLayout(true)
        reconcilePlayerPresentation(in: window, fullScreen: false)
        precondition(!player.fullScreenLayout && hostedTrafficLights.allSatisfy { !$0.isHidden })
        reconcilePlayerPresentation(in: window, fullScreen: true)
        precondition(playerUsesFullScreenSpacing)
        reconcilePlayerPresentation(in: window, fullScreen: false)
        precondition(!player.fullScreenLayout && hostedTrafficLights.allSatisfy { !$0.isHidden })
        log("PASS: failed fullscreen entry/exit reconciliation restores geometry and native controls")
        log("PASS: playback clearance animates in/out over 250 ms and restores its windowed position")
        measurements.sort()
        log(String(format: "PASS: toolbar resize 820–1600 pt, LCD bounds; synchronous layout median %.2f ms, max %.2f ms", measurements[measurements.count / 2], measurements.last ?? 0))
    }

    func checkPlayerHeaderSearch() async -> Bool {
        guard let window else { return false }
        let savedFrame = window.frame, savedSearch = search, savedText = searchField.stringValue
        let savedPrompt = searchField.placeholderString, savedChange = onSearchChange
        let savedResponder = window.firstResponder
        defer {
            search = savedSearch; onSearchChange = savedChange
            searchField.stringValue = savedText; searchField.placeholderString = savedPrompt
            window.setFrame(savedFrame, display: false)
            updateSearchVisibility(); layoutPlayerHeader(); window.makeFirstResponder(savedResponder)
        }
        let owner = NSObject()
        var query = ""
        setSearch(owner: owner, visible: true, prompt: "Search", text: "check", onChange: { query = $0 })
        var frame = window.frame; frame.size.width = 820; window.setFrame(frame, display: false)
        updateSearchVisibility(); layoutPlayerHeader()
        guard searchField.isHidden && !searchButton.isHidden else { return false }
        searchButton.performClick(nil)
        await Task.yield()
        guard !searchField.isHidden && searchButton.isHidden && searchField.currentEditor() != nil else { return false }
        searchField.stringValue = "new query"
        controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: searchField))
        log("[search check] focused=\(searchField.editing), editor=\(searchField.currentEditor() != nil), oldFilterUnchanged=\(query == "check")")
        guard query == "check" && searchField.editing else { return false }
        log("[search check] appearance field=\(searchField.effectiveAppearance.name.rawValue), editor=\(String(describing: searchField.currentEditor()?.effectiveAppearance.name.rawValue))")
        if let root = searchField.superview, let bitmap = root.bitmapImageRepForCachingDisplay(in: root.bounds) {
            let savedAppearance = NSAppearance.current
            NSAppearance.current = root.effectiveAppearance
            root.cacheDisplay(in: root.bounds, to: bitmap)
            NSAppearance.current = savedAppearance
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "/tmp/plr-search-focused-header.png"))
        }
        if let editor = searchField.currentEditor() as? NSTextView {
            editor.string = String(repeating: "long search query ", count: 30)
            editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
            searchField.revealCaret()
            log("[search check] long query visible=\(editor.visibleRect), bounds=\(editor.bounds), selected=\(editor.selectedRange())")
            guard editor.visibleRect.maxX > 170 else { return false }
            let panelEscape = self.control(searchField, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
            log("[search check] panel escape handled=\(panelEscape), panelHidden=\(globalSearchPanel.isHidden), editor=\(searchField.currentEditor() != nil)")
            guard panelEscape && globalSearchPanel.isHidden && searchField.currentEditor() != nil else { return false }
            let fieldEscape = self.control(searchField, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
            log("[search check] field escape handled=\(fieldEscape), editor=\(searchField.currentEditor() != nil), focused=\(searchField.editing)")
            guard fieldEscape && searchField.currentEditor() == nil && !searchField.editing else { return false }
        } else { return false }
        window.makeFirstResponder(searchField); searchField.selectText(nil); searchField.setEditing(true)
        guard let outside = NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 10, y: 10), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1) else { return false }
        guard handleSearchPointerDown(outside) === outside && searchField.currentEditor() == nil && !searchField.editing else { return false }
        searchField.stringValue = ""
        controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification, object: searchField))
        guard searchField.isHidden && !searchButton.isHidden else { return false }
        setSearch(owner: owner, visible: false, prompt: "Search", text: "", onChange: { _ in })
        guard searchField.isHidden && searchButton.isHidden else { return false }
        log("PASS: search focuses with scale, scrolls its long query to the caret, defocuses on Escape/outside clicks and releases page ownership")
        return true
    }
}
#endif
#endif
