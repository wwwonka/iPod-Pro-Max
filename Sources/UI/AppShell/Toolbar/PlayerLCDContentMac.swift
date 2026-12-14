#if canImport(AppKitBackend)
import AppKit
import AppLogic
import MacTheme
import MediaKit
import SwiftCrossUI

@MainActor final class PlayerLCDContent: NSView {
    private let playback = AppModel.shared.playback
    private let display = AppModel.shared.player
    private let activities = AppModel.shared.activity
    private let title = LCDMarquee()
    private let subtitle = LCDMarquee(fontSize: PlayerLCDStyle.subtitleSize, weight: .regular, color: .secondaryLabelColor)
    private let elapsed = PassiveLCDLabel(labelWithString: "")
    private let remaining = ToolbarPlaybackButton()
    private let previousMode = LCDModeButton(), nextMode = LCDModeButton()
    private let cover = LCDArtworkButton()
    private let more = ToolbarPlaybackButton()
    private let cancel = ToolbarPlaybackButton()
    /// Beside the title of a running sync: stops it at once, without asking.
    private let stopSync = ToolbarPlaybackButton()
    private let indicator = PassiveLCDLabel(labelWithString: "")
    private let plot = LCDPlaybackPlot()
    var isSpectrumAnimating: Bool { plot.isSpectrumAnimating }
    private let progressOverlay = LCDProgressOverlay()
    private let spinner = NSProgressIndicator()
    private let hoverTime = LCDHoverLabel(labelWithString: "")
    private var tokens: [NSObjectProtocol] = []
    private var displaySubscription: ChangeObservation?
    private var artworkTask: Task<Void, Never>?
    private var timeTrackID: String?
    private var trackID: String?
    private var lastPresentation = ""
    private var hovered = false
    private var renderedHover = false
    private var tracking: NSTrackingArea?
    private var rendering = false
    private var spinning = false
    private let capturesHiddenWindow = ProcessInfo.processInfo.environment["IPPM_SNAPSHOT"] != nil
    private var isDisplayVisible: Bool { window?.isVisible == true && window?.isMiniaturized == false && window?.occlusionState.contains(.visible) == true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for (button, symbol, label, action) in [
            (more, "ellipsis", PlayerLCDMenu.trackActionsLabel, #selector(showTrackMenu)),
            (cancel, "xmark", PlayerLCDMenu.cancelActivityLabel, #selector(cancelActivity)),
            (stopSync, PlayerLCDPresentation.inlineCancelSymbol, PlayerLCDMenu.cancelLabel, #selector(cancelActivity))] {
            button.setSymbol(symbol, size: PlayerLCDStyle.buttonSize); button.isBordered = false
            button.target = self; button.action = action; button.toolTip = label; button.setAccessibilityLabel(label)
        }
        more.usesAccentTint = true
        stopSync.wantsLayer = true; stopSync.alphaValue = 0; stopSync.isHidden = true
        for (button, symbol, label, selector) in [(previousMode, "chevron.up", PlayerLCDMenu.previousViewLabel, #selector(previousLCDMode)), (nextMode, "chevron.down", PlayerLCDMenu.nextViewLabel, #selector(nextLCDMode))] {
            button.setSymbol(symbol, size: PlayerLCDStyle.chevronSize); button.isBordered = false; button.target = self; button.action = selector
            button.toolTip = label; button.setAccessibilityLabel(label)
            button.makeMenu = { [weak self] in self?.modeMenu() ?? NSMenu() }
            button.wantsLayer = true; button.alphaValue = 0
        }
        remaining.textOnlyHover = true
        (remaining.cell as? NSButtonCell)?.highlightsBy = []
        remaining.alignment = .right
        remaining.title = ""
        remaining.isBordered = false; remaining.font = .monospacedDigitSystemFont(ofSize: PlayerLCDStyle.clockSize, weight: .regular)
        remaining.target = self; remaining.action = #selector(toggleTime)
        remaining.setAccessibilityLabel(PlayerLCDMenu.clockLabel)
        cover.title = ""; cover.imagePosition = .imageOnly
        cover.isBordered = false; cover.imageScaling = .scaleNone
        cover.target = self; cover.action = #selector(revealTrack); cover.setAccessibilityLabel(PlayerLCDMenu.revealLabel)
        elapsed.font = .monospacedDigitSystemFont(ofSize: PlayerLCDStyle.clockSize, weight: .regular); elapsed.textColor = .secondaryLabelColor
        indicator.font = .systemFont(ofSize: PlayerLCDStyle.indicatorSize); indicator.alignment = .center
        hoverTime.font = .monospacedDigitSystemFont(ofSize: PlayerLCDStyle.hoverSize, weight: .medium)
        hoverTime.alignment = .center; hoverTime.drawsBackground = true
        hoverTime.backgroundColor = .controlBackgroundColor; hoverTime.wantsLayer = true; hoverTime.layer?.cornerRadius = PlayerLCDStyle.hoverRadius
        hoverTime.layer?.masksToBounds = true; hoverTime.isHidden = true
        spinner.style = .spinning; spinner.controlSize = .mini; spinner.isDisplayedWhenStopped = false
        for view in [title, subtitle, plot, elapsed, remaining] { view.wantsLayer = true }
        for view in [title, subtitle, elapsed, remaining, cover, plot, more, cancel, stopSync, indicator, spinner, hoverTime, progressOverlay] { addSubview(view) }
        addSubview(plot, positioned: .below, relativeTo: title)
        for view in [previousMode, nextMode] { addSubview(view) }
        addSubview(progressOverlay, positioned: .above, relativeTo: nil)
        plot.onPreview = { [weak self] value in self?.refresh(preview: value) }
        plot.onSpectrumReleaseFinished = { [weak self] in self?.refresh() }
        plot.onHover = { [weak self] value in
            guard let self else { return }
            let overTimeline = value != nil && (self.plot.isScrubbing || (self.plot.hoverPoint.y >= 0 && self.plot.hoverPoint.y <= PlayerLCDStyle.timelineHeight))
            self.progressOverlay.setPointerX(overTimeline ? self.plot.hoverX : nil)
            self.hoverTime.isHidden = !overTimeline || self.activities.list.selected != nil || self.display.resolvedMode == .spectrum
            self.needsLayout = true
            self.hoverTime.stringValue = overTimeline ? value.map { (self.plot.hoverChapter.map { $0 + " · " } ?? "") + self.time($0) } ?? "" : ""
        }
        title.onClick = { [weak self] in
            guard self?.display.resolvedMode == .title else { return }; self?.revealTrack()
        }
        title.tracksClick = true
        displaySubscription = display.didChange.observe { [weak self] in self?.refresh() }
        for name in [NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification, NSWindow.willMiniaturizeNotification, NSWindow.didChangeOcclusionStateNotification, NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification, MacWindowLifecycle.visualActivationDidChange] {
            tokens.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                MainActor.assumeIsolated {
                    guard let self, notification.object as? NSWindow === self.window else { return }
                    self.visibilityChanged()
                }
            })
        }
        setAccessibilityElement(true); setAccessibilityRole(.group); setAccessibilityLabel(PlayerLCDMenu.nowPlayingLabel)
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { tokens.forEach(NotificationCenter.default.removeObserver) }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Keep the centered hover label outside the LCD's clipping mask so it
        // also stays centered over the handle at the two ends of the timeline.
        if window != nil, let header = superview?.superview { header.addSubview(hoverTime, positioned: .above, relativeTo: nil) }
        else { hoverTime.removeFromSuperview() }
        refresh(force: true); visibilityChanged()
    }

    private func visibilityChanged() {
        playback.setVisible(isDisplayVisible)
        display.setVisible(isDisplayVisible)
        if window?.isKeyWindow != true {
            hovered = false; hoverTime.isHidden = true; progressOverlay.setPointerX(nil)
        }
        if !isDisplayVisible { hoverTime.isHidden = true; setSpinning(false); title.stop(); subtitle.stop(); plot.suspendSpectrum() }
        else { refresh(); title.scrollOnce(); subtitle.scrollOnce() }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .inVisibleRect, .activeInKeyWindow], owner: self)
        addTrackingArea(area); tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hovered = true; refresh() }
    override func mouseExited(with event: NSEvent) {
        hovered = false
        plot.clearHover()
        hoverTime.isHidden = true
        progressOverlay.setPointerX(nil)
        refresh()
    }

    func refresh(preview: Double? = nil, force: Bool = false) {
        guard (force || isDisplayVisible || capturesHiddenWindow), !rendering else { return }
        rendering = true; defer { rendering = false }
        let hoverChanged = hovered != renderedHover
        renderedHover = hovered
        let track = playback.track
        let activity = activities.list.selected
        let effective = display.resolvedMode
        let position = preview ?? plot.scrub.proposed ?? playback.position
        var input = PlayerLCDPresentation.Input()
        input.track = track.map {
            PlayerLCDPresentation.Track(id: $0.id, title: $0.title, artist: $0.artist, album: $0.album, path: $0.path ?? "",
                                        playbackTitle: $0.playbackTitle, playbackSubtitle: $0.playbackSubtitle)
        }
        input.playing = playback.playing; input.error = playback.error
        input.position = position; input.duration = playback.duration; input.rate = playback.rate
        input.mode = display.mode; input.effectiveMode = effective
        input.lyrics = display.lyrics; input.lyricIndex = display.lyricIndex
        input.showsRemaining = display.showsRemaining; input.idleDetail = display.idleDetail
        input.activity = activity; input.activityCount = activities.list.items.count
        input.hovered = hovered
        let shown = PlayerLCDPresentation(input)
        let presentationChanged = shown.contentKey != lastPresentation
        if presentationChanged {
            // Crossfade content only. The shared placeholder, clock and glass
            // remain stable when moving between tracks with identical artwork.
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                for view in [title, subtitle] {
                    let fade = CATransition(); fade.type = .fade; fade.duration = PlayerLCDStyle.contentFade
                    view.layer?.add(fade, forKey: "trackContent")
                }
            }
            lastPresentation = shown.contentKey
        }
        for view in [previousMode, nextMode] {
            fade(view, to: hovered && shown.canChangeView ? 1 : 0, animated: hoverChanged)
            view.isEnabled = shown.canChangeView
        }
        let available = shown.available
        cover.isHidden = shown.coverHidden
        cover.isEnabled = track.map { display.canReveal($0.id) } ?? false
        more.isHidden = shown.moreHidden
        more.isEnabled = !shown.moreHidden
        elapsed.isHidden = shown.timeHidden
        remaining.isHidden = shown.timeHidden
        setSpinning(shown.spinning)
        for view in [cancel, indicator] { view.isHidden = shown.activityControlsHidden }
        cancel.isHidden = shown.cancelHidden
        // Fades in with the sync and out when it ends, like the LCD's other controls.
        if shown.inlineCancelVisible { stopSync.isHidden = false; stopSync.isEnabled = true }
        else { stopSync.isEnabled = false }
        fade(stopSync, to: shown.inlineCancelVisible ? 1 : 0, animated: true)
        indicator.stringValue = shown.indicator
        if activity != nil { hoverTime.isHidden = true }
        title.setText(shown.titleText); subtitle.stringValue = shown.subtitleText
        title.isHidden = shown.titleHidden; subtitle.isHidden = shown.subtitleHidden
        plot.activity = activity
        if activity != nil {
            plot.needsDisplay = true
            cancel.isEnabled = shown.cancelEnabled
            cancel.setSymbol(shown.cancelSymbol, size: PlayerLCDStyle.buttonSize)
        }
        let canLoopText = track != nil && activity == nil && (effective == .title || effective == .lyrics) && isDisplayVisible
        title.canAnimate = canLoopText
        let trackOpacity = CGFloat(shown.metadataOpacity)
        let spectrumOverlay = (available || plot.isReleasingSpectrum) && effective == .spectrum
        let active = MacWindowLifecycle.shared.isWindowVisuallyActive(window)
        let metadataOpacity: CGFloat = spectrumOverlay ? 0 : trackOpacity * (active ? 1 : PlayerLCDStyle.inactiveMetadata)
        fade(title, to: metadataOpacity, animated: hoverChanged && spectrumOverlay)
        fade(subtitle, to: metadataOpacity, animated: hoverChanged && spectrumOverlay)
        fade(more, to: shown.moreVisible ? 1 : 0, animated: hoverChanged)
        if playback.duration > 0 || elapsed.stringValue.isEmpty || track == nil {
            let nextElapsed = shown.elapsedText
            let nextRemaining = shown.remainingText
            if timeTrackID != track?.id, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                for view in [elapsed, remaining] {
                    let fade = CATransition(); fade.type = .fade; fade.duration = PlayerLCDStyle.timeFade
                    view.layer?.add(fade, forKey: "timeContent")
                }
            }
            elapsed.stringValue = nextElapsed; remaining.title = nextRemaining
            timeTrackID = track?.id
        }
        elapsed.alphaValue = 1; remaining.alphaValue = 1
        elapsed.textColor = active ? .secondaryLabelColor : NSColor.labelColor.withAlphaComponent(PlayerLCDStyle.inactiveClock)
        remaining.refreshTextTint()
        subtitle.canAnimate = title.canAnimate
        title.isPaused = !playback.playing
        subtitle.isPaused = !playback.playing
        fade(plot, to: 1, animated: false)
        plot.update(trackID: track?.id, position: position, duration: playback.duration, mode: effective, samples: playback.samples, chapters: display.chapters)
        let showReleasingSpectrum = !available && activity == nil && playback.error.isEmpty && plot.isReleasingSpectrum
        plot.isHidden = !available && !showReleasingSpectrum
        if effective == .spectrum { hoverTime.isHidden = true }
        progressOverlay.isHidden = !available && activity == nil
        progressOverlay.update(position: position, duration: playback.duration, activity: activity, proposed: plot.scrub.proposed, chapters: display.chapters, playing: playback.playing && activity == nil)
        if trackID != track?.id {
            trackID = track?.id; artworkTask?.cancel()
            if let track, let key = track.artworkKey, let file = playback.cover(of: track) {
                if cover.displayedArtworkKey != key {
                    let id = track.id
                    artworkTask = Task { [weak self] in
                        let image = await ThumbnailStore.shared.image(file, pixels: PlayerLCDStyle.artworkPixels)
                        guard !Task.isCancelled, self?.trackID == id else { return }
                        self?.cover.showArtwork(image, key: key)
                    }
                }
            } else { cover.showArtwork(nil, key: nil) }
        }
        setAccessibilityValue(shown.accessibilityValue)
        if presentationChanged || hoverChanged { needsLayout = true; layoutSubtreeIfNeeded() }
    }

    private func setSpinning(_ value: Bool) {
        guard spinning != value else { return }
        spinning = value
        if value { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
    }

    private func fade(_ view: NSView, to opacity: CGFloat, animated: Bool) {
        guard abs(view.alphaValue - opacity) > 0.001 else { return }
        let start = view.layer?.presentation()?.opacity ?? Float(view.alphaValue)
        view.alphaValue = opacity
        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let animation = CABasicAnimation(keyPath: "opacity")
            animation.fromValue = start; animation.toValue = Float(opacity)
            animation.duration = hovered ? PlayerLCDStyle.hoverIn : PlayerLCDStyle.hoverOut
            animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            view.layer?.add(animation, forKey: "metadataHover")
        }
    }

    override func layout() {
        super.layout()
        let frames = PlayerLCDLayout(width: bounds.width, height: bounds.height, hasCover: !cover.isHidden,
                                     naturalTitleWidth: title.naturalWidth, baseline: title.baselineFromBottom,
                                     xHeight: title.xHeight, canStop: stopSync.isEnabled, rate: playback.rate,
                                     idle: playback.track == nil && activities.list.selected == nil,
                                     expanded: display.resolvedMode == .waveform || display.resolvedMode == .spectrum,
                                     hasActivity: activities.list.selected != nil)
        cover.frame = frames.cover
        previousMode.frame = frames.previousMode
        nextMode.frame = frames.nextMode
        title.frame = frames.title
        subtitle.frame = frames.subtitle
        elapsed.frame = frames.elapsed
        remaining.frame = frames.remaining
        more.frame = frames.more
        stopSync.frame = frames.stopSync
        cancel.frame = frames.cancel
        indicator.frame = frames.indicator
        plot.frame = frames.plot
        progressOverlay.frame = frames.progressOverlay
        spinner.frame = frames.spinner
        let handle = convert(progressOverlay.hoverHandleRect, from: progressOverlay)
        // Match the 3 pt bottom clearance of the LCD inside the toolbar.
        let tooltip = PlayerLCDLayout.tooltip(handle: handle, textWidth: hoverTime.intrinsicContentSize.width)
        hoverTime.frame = convert(tooltip, to: hoverTime.superview)
    }

    override func scrollWheel(with event: NSEvent) { plot.scrollWheel(with: event) }

    #if APP_CHECKS
    func checkReactiveWaveformPlayback() async -> Bool {
        await playback.waitForAnalysis()
        display.choose(.waveform)
        window?.makeKeyAndOrderFront(nil)
        refresh(force: true); layoutSubtreeIfNeeded()
        let initial = plot.waveformSnapshot
        var changed = false
        for _ in 0..<20 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            if plot.waveformSnapshot != initial { changed = true; break }
        }
        guard changed, plot.isSpectrumAnimating else { log("FAIL: waveform must follow real audio while visible"); return false }
        if let bitmap = bitmapImageRepForCachingDisplay(in: bounds) {
            cacheDisplay(in: bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "/tmp/ippm-reactive-waveform.png"))
        }
        playback.setPlaying(false)
        for _ in 0..<100 {
            if !plot.isSpectrumAnimating { break }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        guard !plot.isSpectrumAnimating, plot.waveformSnapshot.allSatisfy({ $0 == 0 }) else {
            log("FAIL: paused waveform must settle to silence and stop its display link"); return false
        }
        playback.setPlaying(true)
        try? await Task.sleep(nanoseconds: 200_000_000)
        guard plot.isSpectrumAnimating else { log("FAIL: waveform must resume with playback"); return false }
        window?.orderOut(nil)
        try? await Task.sleep(nanoseconds: 100_000_000)
        guard !plot.isSpectrumAnimating else { log("FAIL: hidden waveform must stop its display link"); return false }
        log("PASS: waveform follows real audio, rests and stops at pause, resumes and stops when hidden")
        return true
    }

    func checkScrollRouting() {
        LCDWaveform().checkReactiveRendering()
        // Exercise both event entry points: a child hit and a hit elsewhere in
        // the LCD. Vertical scrolls and horizontal scrolls while idle are ignored.
        for horizontal: Int32 in [0, 12] {
            let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                             wheel1: 10, wheel2: horizontal, wheel3: 0)!
            let event = NSEvent(cgEvent: cg)!
            scrollWheel(with: event)
            plot.scrollWheel(with: event)
        }
        plot.update(trackID: "scroll-check", position: 0, duration: 60, mode: .title, samples: [], chapters: [])
        let vertical = NSEvent(cgEvent: CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                               wheel1: 10, wheel2: 0, wheel3: 0)!)!
        scrollWheel(with: vertical)
        plot.scrollWheel(with: vertical)
        for delta: Int32 in [-20, -1, 1, 20] {
            let horizontal = NSEvent(cgEvent: CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                                     wheel1: 0, wheel2: delta, wheel3: 0)!)!
            scrollWheel(with: horizontal); plot.scrollWheel(with: horizontal)
            precondition(plot.scrub.proposed == nil, "Discrete wheel gestures must finish")
        }
        for type: CGEventType in [.leftMouseDown, .leftMouseDragged, .leftMouseUp] {
            let click = NSEvent(cgEvent: CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: CGPoint(x: 100, y: 4), mouseButton: .left)!)!
            if type == .leftMouseDown { plot.mouseDown(with: click) }
            else if type == .leftMouseDragged { plot.mouseDragged(with: click) }
            else { plot.mouseUp(with: click) }
        }
        precondition(plot.scrub.proposed == nil, "Click/drag release must end the scrub")
        // Cancellation belongs to the entire gesture, not only its proposal.
        var seeks: [Double] = []
        plot.onSeek = { seeks.append($0) }; plot.currentTrackID = { "scroll-check" }
        let down = NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 1, y: 1), modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
        plot.mouseDown(with: down); plot.keyDown(with: escape)
        plot.mouseDragged(with: down); plot.mouseUp(with: down)
        precondition(seeks.isEmpty && plot.scrub.proposed == nil, "Escape prevents a seek until a new gesture")
        plot.mouseDown(with: down); plot.mouseUp(with: down)
        precondition(seeks.count == 1, "A fresh gesture works after cancellation")
        plot.frame = NSRect(x: 0, y: 0, width: 600, height: 40)
        plot.update(trackID: "scroll-check", position: 0, duration: 60, mode: .spectrum, samples: [], chapters: [])
        var windowDrags = 0
        plot.onWindowDrag = { _ in windowDrags += 1 }
        let bars = NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 300, y: 22), modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 2, clickCount: 1, pressure: 1)!
        plot.mouseMoved(with: bars)
        precondition(hoverTime.isHidden && hoverTime.stringValue.isEmpty, "Hovering spectrum bars must not show a timestamp")
        let timeline = NSEvent.mouseEvent(with: .mouseMoved, location: NSPoint(x: 300, y: 4), modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 3, clickCount: 0, pressure: 0)!
        plot.mouseMoved(with: timeline)
        precondition(!hoverTime.isHidden && hoverTime.stringValue == "0:30", "Only the mini timeline previews the target time")
        plot.mouseExited(with: bars)
        precondition(hoverTime.isHidden && hoverTime.stringValue.isEmpty, "Leaving the plot clears the tooltip")
        plot.mouseMoved(with: bars)
        plot.mouseDown(with: bars); plot.mouseDragged(with: bars); plot.mouseUp(with: bars)
        precondition(windowDrags == 1 && seeks.count == 1 && plot.scrub.proposed == nil, "Spectrum bars route to window dragging without seeking")
        plot.mouseDown(with: down); plot.mouseUp(with: down)
        precondition(seeks.count == 2, "The mini timeline remains seekable in spectrum mode")
        plot.onWindowDrag = nil
        for text in ["0:30", "12:34", "1:02:03"] {
            hoverTime.stringValue = text
            hoverTime.frame.size = NSSize(width: hoverTime.intrinsicContentSize.width + 10, height: 15)
            hoverTime.layoutSubtreeIfNeeded()
            hoverTime.checkTextFits()
        }
        log("PASS: hover time fits without ellipsis; spectrum bars drag the window, while its mini timeline still seeks")
        plot.onSeek = { AppModel.shared.playback.seek($0) }
        plot.currentTrackID = { AppModel.shared.playback.track?.id }
        log("PASS: Escape cancels the full scrub gesture; a new press restores seeking")
        refresh(force: true)
        precondition(title.isHidden, "Idle LCD must not show a device or app name")
        precondition(subviews.firstIndex(of: progressOverlay)! > subviews.firstIndex(of: subtitle)!, "Progress must draw above the metadata")
        progressOverlay.checkHoverRendering()
        log("PASS: LCD vertical/horizontal scroll and click/drag without responder recursion; idle title hidden")
    }

    func checkInactiveAppearance() {
        guard let window, !window.isKeyWindow else { preconditionFailure("Inactive appearance requires a background window") }
        let oldMode = display.mode
        display.choose(.title); refresh(force: true)
        precondition(abs(title.alphaValue - 0.45) < 0.001 && abs(subtitle.alphaValue - 0.45) < 0.001)
        precondition(abs((elapsed.textColor?.alphaComponent ?? 1) - 0.3) < 0.001)
        let tint = remaining.attributedTitle.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        precondition(abs((tint?.alphaComponent ?? 1) - 0.3) < 0.001)
        func checkSidebar(_ view: NSView) {
            if let cell = view as? Sidebar.SidebarCell {
                if let text = cell.textField { precondition(abs(text.alphaValue - 0.45) < 0.001) }
                if let header = cell.headerLabel { precondition(abs(header.alphaValue - 0.45) < 0.001) }
            }
            view.subviews.forEach(checkSidebar)
        }
        if let root = window.contentView { checkSidebar(root) }
        findVolumeSlider(in: window.contentView?.superview ?? window.contentView)?.checkInactiveFill()
        display.choose(oldMode); refresh(force: true)
        log("PASS: inactive LCD metadata, both clocks and sidebar headings share restrained emphasis")
    }

    func checkComposition() {
        LCDArtworkButton.checkTransitions(in: self, behind: cover)
        guard playback.track != nil, activities.list.selected == nil else { return }
        func snapshot(_ name: String) {
            guard let root = name == "timeline-hover" ? hoverTime.superview : superview, let bitmap = root.bitmapImageRepForCachingDisplay(in: root.bounds) else { return }
            root.cacheDisplay(in: root.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "/tmp/plr-composition-" + name + ".png"))
        }
        let previousMode = display.mode, previousHover = hovered
        defer { hovered = previousHover; display.choose(previousMode); refresh(force: true) }
        display.choose(.title); refresh(force: true); layoutSubtreeIfNeeded()
        precondition(cover.frame == NSRect(x: 0, y: 0, width: bounds.height, height: bounds.height))
        precondition(progressOverlay.frame.minX == cover.frame.maxX && progressOverlay.frame.maxX == bounds.maxX)
        precondition(!more.isHidden && more.usesAccentTint && more.frame.minX == title.frame.maxX + 2)
        precondition(abs(title.frame.midX - (cover.frame.maxX + 6 + bounds.width - 19) / 2) < 0.1, "Title centering does not include the actions button")
        precondition(layer?.animation(forKey: kCATransition) == nil, "Track transitions must never fade the whole LCD")
        precondition(elapsed.alphaValue == 1 && remaining.alphaValue == 1)
        precondition(remaining.textOnlyHover, "The remaining time uses glyph feedback without a hover plate")
        title.checkLoop(); subtitle.checkLoop()
        snapshot("title")
        hovered = true; refresh(force: true); layoutSubtreeIfNeeded()
        precondition(more.alphaValue == 1)
        snapshot("title-hover")
        progressOverlay.setPointerX(progressOverlay.bounds.width - 2)
        hoverTime.stringValue = "1:59"; hoverTime.isHidden = false
        needsLayout = true; layoutSubtreeIfNeeded()
        let label = convert(hoverTime.frame, from: hoverTime.superview)
        let handle = convert(progressOverlay.hoverHandleRect, from: progressOverlay)
        precondition(abs(label.midX - handle.midX) < 0.01, "Hover time stays centered on the pointer, including at the edge")
        snapshot("timeline-hover")
        progressOverlay.setPointerX(nil); hoverTime.isHidden = true
        display.choose(.spectrum); hovered = true; refresh(force: true); layoutSubtreeIfNeeded()
        precondition(more.isHidden && title.isHidden && subtitle.isHidden && plot.alphaValue == 1, "Spectrum hover must preserve the visualization")
        snapshot("spectrum-hover")
        let spectrumHover = NSEvent.mouseEvent(with: .mouseMoved, location: plot.convert(NSPoint(x: plot.bounds.midX, y: 22), to: nil), modifierFlags: [], timestamp: 0, windowNumber: window?.windowNumber ?? 0, context: nil, eventNumber: 3, clickCount: 0, pressure: 0)!
        plot.mouseMoved(with: spectrumHover)
        layoutSubtreeIfNeeded()
        precondition(hoverTime.isHidden, "Hovering the spectrum never reveals the timestamp")
        snapshot("spectrum-time")
        precondition(self.previousMode.alphaValue == 1 && nextMode.alphaValue == 1 && self.previousMode.isEnabled)
        previousLCDMode(); nextLCDMode()
        precondition(display.mode == .spectrum, "LCD chevrons cycle both ways")
        hovered = false; refresh(force: true)
        precondition(more.alphaValue == 0 && title.alphaValue == 0 && !more.isEnabled)
        precondition(self.previousMode.frame.minX == bounds.width - 16)
        precondition(subviews.firstIndex(of: progressOverlay)! > subviews.firstIndex(of: nextMode)!)
        display.choose(.waveform); refresh(force: true); layoutSubtreeIfNeeded(); snapshot("waveform")
        log("PASS: right-side LCD controls below timeline; spectrum hover preserves bars; artwork and accent title actions")
    }
    #endif

    private func findVolumeSlider(in view: NSView?) -> PlayerVolumeSlider? {
        guard let view else { return nil }
        if let slider = view as? PlayerVolumeSlider { return slider }
        for child in view.subviews { if let found = findVolumeSlider(in: child) { return found } }
        return nil
    }
    private func time(_ value: Double) -> String { PlayerLCDPresentation.time(value) }
    @objc private func previousLCDMode() { changeLCDMode(-1) }
    @objc private func nextLCDMode() { changeLCDMode(1) }
    private func changeLCDMode(_ direction: Int) {
        let current = activities.list.selected.map { PlayerLCDSection.activity($0.id) } ?? .playback(display.mode)
        let next = PlayerLCDSection.next(from: current, direction: direction, hasLyrics: !display.lyrics.isEmpty,
                                        activityIDs: activities.list.items.map(\.id))
        switch next {
        case .playback(let mode): activities.select(nil); display.choose(mode)
        case .activity(let id): activities.select(id)
        }
    }
    @objc private func toggleTime() { display.toggleTime() }
    @objc private func revealTrack() { if let id = playback.track?.id, display.canReveal(id) { display.onReveal?(id) } }
    @objc private func cancelActivity() {
        guard let activity = activities.list.selected else { return }
        switch PlayerLCDMenu.cancellation(activity) {
        case .dismiss: activities.dismiss(activity.id)
        case .cancel: activities.cancel(activity.id)
        case .confirm:
            let question = PlayerLCDMenu.cancelSync
            let alert = NSAlert(); alert.messageText = question.title
            alert.addButton(withTitle: question.cancel); alert.addButton(withTitle: question.action)
            guard let window else { return }
            alert.beginSheetModal(for: window) { result in if result == .alertSecondButtonReturn { Task { @MainActor in self.activities.cancel(activity.id) } } }
        }
    }

    private func modeMenu() -> NSMenu {
        menu(PlayerLCDMenu.modes(mode: display.mode, hasTrack: playback.track != nil, activities: activities.list))
    }

    private func menu(_ items: [PlayerLCDMenu.Item]) -> NSMenu {
        let result = NSMenu(); result.autoenablesItems = false
        for value in items {
            if value.title.isEmpty { result.addItem(.separator()); continue }
            let item = NSMenuItem(title: value.title, action: value.action == nil ? nil : #selector(performMenuAction(_:)), keyEquivalent: "")
            item.target = self; item.representedObject = value.action
            item.state = value.checked ? .on : .off; item.isEnabled = value.enabled
            if !value.children.isEmpty { item.submenu = menu(value.children) }
            result.addItem(item)
        }
        return result
    }

    @objc private func performMenuAction(_ sender: NSMenuItem) {
        guard let action = sender.representedObject as? PlayerLCDMenu.Action else { return }
        switch action {
        case .mode(let mode): activities.select(nil); display.choose(mode)
        case .activity(let id): activities.select(id)
        case .reveal: revealTrack()
        case .info: showTrackInfo()
        case .favorite: toggleFavorite()
        case .rate(let value): playback.setRate(value)
        }
    }

    @objc private func showTrackMenu() {
        let track = playback.track
        menu(PlayerLCDMenu.track(hasTrack: track != nil, canReveal: track.map { display.canReveal($0.id) } ?? false,
                                 favorite: track.flatMap { display.favoriteValue($0.id) },
                                 spoken: track.map { $0.playbackKind != .music } ?? false, rate: playback.rate))
            .popUp(positioning: nil, at: NSPoint(x: 0, y: more.bounds.maxY), in: more)
    }

    @objc private func showTrackInfo() { if let track = playback.track { MetadataEditorController.shared.open(rows: [track], index: 0) } }
    @objc private func toggleFavorite() {
        guard let track = playback.track, let current = display.favoriteValue(track.id) else { return }
        display.onFavorite?(track.id, !current)
    }
}
#endif
