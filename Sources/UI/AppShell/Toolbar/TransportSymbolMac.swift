import AppLogic
#if canImport(AppKitBackend)
import AppKit
import MacTheme
import Symbols

/// AppKit owns the symbol transition and its interruption; no custom drawing masks.
@MainActor final class TransportSymbolView: NSView {
    /// `system` lets AppKit animate symbol images; `crossfade` pins the speaker mouth;
    /// `pinned` pins the glyph's ink centre, for glyphs whose boxes differ (play/pause).
    enum Transition { case system, crossfade, pinned }
    var transition: Transition = .system
    private let current = NSImageView(), outgoing = NSImageView()
    private let waveViews = [NSImageView(), NSImageView(), NSImageView()]
    private let slashShape = CAShapeLayer()
    private(set) var symbol = ""
    private var currentAnchor = NSPoint.zero, outgoingAnchor = NSPoint.zero
    private var speakerLevelActive = -1
    private var activeWaveVisibility = [false, false, false]
    private var slashShown = false
    private var rawCurrent: (name: String, image: NSImage, anchor: NSPoint)?
    private var rawOutgoing: (name: String, image: NSImage, anchor: NSPoint)?
    private var cascadeToken: UInt64 = 0
    private var cascadeWorkItems: [DispatchWorkItem] = []

    #if APP_CHECKS
    static func checkSpeakerAlignment() {
        let view = TransportSymbolView(frame: NSRect(x: 0, y: 0, width: 28, height: 32))
        view.transition = .crossfade
        view.tint = .white
        for name in ["speaker.slash.fill", "speaker.wave.1.fill", "speaker.wave.2.fill", "speaker.wave.3.fill"] {
            view.setSymbol(name, image: systemSymbol(name, pointSize: TransportSymbolStyle.speakerPointSize), animated: false)
            view.layoutSubtreeIfNeeded()
            let mouth = NSPoint(x: view.current.frame.minX + view.currentAnchor.x, y: view.current.frame.minY + view.currentAnchor.y)
            precondition(abs(mouth.x - 4) < 0.01 && abs(mouth.y - 16) < 0.01, "Speaker mouth keeps an exact fixed anchor")
            if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                let pxScale = max(1, rep.pixelsWide / 28)
                var hasBodyInk = false
                for x in (4 * pxScale)..<min(9 * pxScale, rep.pixelsWide) {
                    for y in (12 * pxScale)..<min(20 * pxScale, rep.pixelsHigh) where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.2 {
                        hasBodyInk = true
                    }
                }
                precondition(hasBodyInk, "Speaker body must render visible pixels for \(name)")
            }
        }
    }

    static func checkTransportAlignment() {
        let view = TransportSymbolView(frame: NSRect(x: 0, y: 0, width: 28, height: 28))
        view.transition = .pinned
        var anchors: [String: NSPoint] = [:]
        for name in ["play.fill", "pause.fill", "stop.fill"] {
            view.setSymbol(name, image: systemSymbol(name, pointSize: 20), animated: false)
            view.layoutSubtreeIfNeeded()
            let center = NSPoint(x: view.current.frame.minX + view.currentAnchor.x, y: view.current.frame.minY + view.currentAnchor.y)
            precondition(abs(center.x - 14) < 0.01 && abs(center.y - 14) < 0.01, "Transport ink stays on the button centre")
            anchors[name] = view.currentAnchor
        }
        precondition(abs((anchors["play.fill"]?.x ?? 0) - (anchors["pause.fill"]?.x ?? 0)) > 0.5, "Play and Pause need different optical anchors")
        log("PASS: Play/Pause/Stop share one ink centre; raw anchors \(String(format: "%.2f/%.2f", anchors["play.fill"]?.x ?? 0, anchors["pause.fill"]?.x ?? 0)) pt")
    }
    #endif

    var hasImage: Bool { current.image != nil }
    private var storedTint: NSColor?
    var tint: NSColor? {
        get { storedTint }
        set { setTint(newValue, fadeDuration: 0) }
    }

    func setTint(_ color: NSColor?, fadeDuration: TimeInterval) {
        let changed = storedTint != color
        storedTint = color
        applyTint(fadeDuration: changed ? fadeDuration : 0)
    }

    private func applyTint(fadeDuration: TimeInterval = 0) {
        let saved = NSAppearance.current; NSAppearance.current = effectiveAppearance
        defer { NSAppearance.current = saved }
        let nextTint = storedTint?.withAlphaComponent(1)
        let nextAlpha = storedTint?.alphaComponent ?? 1
        let resolvedCGColor = (storedTint ?? .secondaryLabelColor).cgColor
        if fadeDuration > 0, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = fadeDuration
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            current.layer?.add(fade, forKey: "glyphHoverTint")
            outgoing.layer?.add(fade, forKey: "glyphHoverTint")
            for w in waveViews { w.layer?.add(fade, forKey: "glyphHoverTint") }
            let strokeAnim = CABasicAnimation(keyPath: "strokeColor")
            strokeAnim.fromValue = slashShape.presentation()?.strokeColor ?? slashShape.strokeColor
            strokeAnim.toValue = resolvedCGColor
            strokeAnim.duration = fadeDuration
            strokeAnim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            slashShape.add(strokeAnim, forKey: "glyphHoverTint")
        } else {
            current.layer?.removeAnimation(forKey: "glyphHoverTint")
            outgoing.layer?.removeAnimation(forKey: "glyphHoverTint")
            for w in waveViews { w.layer?.removeAnimation(forKey: "glyphHoverTint") }
            slashShape.removeAnimation(forKey: "glyphHoverTint")
        }
        current.contentTintColor = nextTint
        outgoing.contentTintColor = nextTint
        let wipeActive = current.layer?.mask != nil || outgoing.layer?.mask != nil
        if wipeActive {
            current.alphaValue = nextAlpha
            outgoing.alphaValue = nextAlpha
        } else if speakerLevelActive >= 0 {
            current.alphaValue = slashShown ? 0 : nextAlpha
            outgoing.alphaValue = slashShown ? nextAlpha : 0
        } else {
            current.alphaValue = nextAlpha
        }
        for (idx, w) in waveViews.enumerated() {
            w.contentTintColor = nextTint
            if speakerLevelActive >= 0 {
                w.alphaValue = activeWaveVisibility[idx] ? nextAlpha : 0
            }
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        slashShape.strokeColor = resolvedCGColor
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyTint(fadeDuration: 0)
    }

    override init(frame: NSRect) {
        super.init(frame: frame); wantsLayer = true
        current.imageScaling = .scaleNone; current.imageAlignment = .alignCenter
        current.wantsLayer = true; current.setAccessibilityElement(false)
        outgoing.imageScaling = .scaleNone; outgoing.imageAlignment = .alignCenter
        outgoing.wantsLayer = true; outgoing.setAccessibilityElement(false)
        addSubview(outgoing); addSubview(current)
        for w in waveViews {
            w.imageScaling = .scaleNone; w.imageAlignment = .alignCenter
            w.wantsLayer = true; w.alphaValue = 0; w.setAccessibilityElement(false)
            addSubview(w)
        }
        slashShape.fillColor = nil
        slashShape.lineCap = .round
        slashShape.lineWidth = TransportSymbolStyle.slashWidth
        slashShape.opacity = 0
        slashShape.strokeEnd = 0
        layer?.addSublayer(slashShape)
    }

    required init?(coder: NSCoder) { fatalError() }
    deinit { cascadeWorkItems.forEach { $0.cancel() } }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func cancelCascade() {
        cascadeToken &+= 1
        for item in cascadeWorkItems { item.cancel() }
        cascadeWorkItems.removeAll()
        current.layer?.mask = nil
        outgoing.layer?.mask = nil
    }

    func setSpeakerCascade(from oldLevel: Int, to newLevel: Int, pointSize: Double, animated: Bool) {
        cancelCascade()
        let change = SpeakerTransition(from: oldLevel, to: newLevel)
        let finalName = change.symbol
        symbol = finalName
        speakerLevelActive = newLevel

        let canvas = bounds.size.width > 0 && bounds.size.height > 0 ? bounds.size : TransportSymbolStyle.defaultCanvas
        guard let parts = TransportGlyphs.speakerParts(pointSize: pointSize, canvas: canvas) else {
            speakerLevelActive = -1
            current.image = systemSymbol(finalName, pointSize: pointSize)
            applyTint()
            return
        }

        ensureSpeakerLayers(parts: parts, canvas: canvas)
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let runAnimated = animated && oldLevel != newLevel && !reduced

        guard runAnimated else {
            applySpeakerInstant(level: newLevel)
            return
        }

        let token = cascadeToken
        let stepInterval = TransportSymbolStyle.waveStep
        let waveFadeDuration = TransportSymbolStyle.waveFade
        let slashDuration = TransportSymbolStyle.slashDuration
        var delay: TimeInterval = 0

        func schedule(_ offset: TimeInterval, _ action: @escaping @MainActor () -> Void) {
            if offset <= 0 {
                action()
                return
            }
            let item = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.cascadeToken == token else { return }
                    action()
                }
            }
            cascadeWorkItems.append(item)
            DispatchQueue.main.asyncAfter(deadline: .now() + offset, execute: item)
        }

        for part in change.parts {
            switch part {
            case .wave(let index, let visible):
                schedule(delay) { [weak self] in self?.fadeWave(index: index, visible: visible, duration: waveFadeDuration) }
                delay += stepInterval
            case .slash(let appearing):
                schedule(appearing ? TransportSymbolStyle.muteSlashDelay : 0) { [weak self] in
                    self?.animateStaticBodySlash(appearing: appearing, parts: parts, duration: slashDuration, token: token)
                }
                if !appearing { delay = slashDuration * TransportSymbolStyle.unmuteWaveDelay }
            }
        }
    }

    private func ensureSpeakerLayers(parts: TransportGlyphs.SpeakerParts, canvas: NSSize) {
        let frame = NSRect(origin: .zero, size: canvas)
        rawCurrent = ("speaker.fill", parts.body, parts.anchor)
        rawOutgoing = ("speaker.slash.fill", parts.bodySlashed, parts.anchor)
        currentAnchor = parts.anchor
        outgoingAnchor = parts.anchor
        if current.image !== parts.body { current.image = parts.body }
        if outgoing.image !== parts.bodySlashed { outgoing.image = parts.bodySlashed }
        current.frame = frame; current.imageAlignment = .alignCenter
        outgoing.frame = frame; outgoing.imageAlignment = .alignCenter
        for (i, w) in waveViews.enumerated() {
            if w.image !== parts.waves[i] { w.image = parts.waves[i] }
            w.frame = frame; w.imageAlignment = .alignCenter
        }
        let path = CGMutablePath()
        path.move(to: parts.slashStart)
        path.addLine(to: parts.slashEnd)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        slashShape.frame = frame
        slashShape.path = path
        CATransaction.commit()
    }

    private func applySpeakerInstant(level: Int) {
        let tintAlpha = storedTint?.alphaComponent ?? 1
        current.layer?.mask = nil
        outgoing.layer?.mask = nil
        current.layer?.removeAllAnimations()
        outgoing.layer?.removeAllAnimations()
        for w in waveViews { w.layer?.removeAllAnimations() }
        slashShape.removeAllAnimations()

        let muted = (level == 0)
        slashShown = muted
        activeWaveVisibility = [level >= 1, level >= 2, level >= 3]
        CATransaction.begin(); CATransaction.setDisableActions(true)
        current.alphaValue = muted ? 0 : tintAlpha
        outgoing.alphaValue = muted ? tintAlpha : 0
        slashShape.strokeEnd = muted ? 1 : 0
        slashShape.opacity = muted ? 1 : 0
        for (i, w) in waveViews.enumerated() {
            w.alphaValue = activeWaveVisibility[i] ? tintAlpha : 0
        }
        CATransaction.commit()
        applyTint(fadeDuration: 0)
    }

    private func fadeWave(index: Int, visible: Bool, duration: TimeInterval) {
        guard waveViews.indices.contains(index) else { return }
        activeWaveVisibility[index] = visible
        let view = waveViews[index]
        let tintAlpha = storedTint?.alphaComponent ?? 1
        let targetAlpha: CGFloat = visible ? tintAlpha : 0
        let currentAlpha = CGFloat(view.layer?.presentation()?.opacity ?? Float(view.alphaValue))
        CATransaction.begin(); CATransaction.setDisableActions(true)
        view.alphaValue = targetAlpha
        CATransaction.commit()
        let anim = CABasicAnimation(keyPath: "opacity")
        anim.fromValue = currentAlpha
        anim.toValue = targetAlpha
        anim.duration = duration
        anim.timingFunction = CAMediaTimingFunction(controlPoints: TransportSymbolStyle.waveCurve.0, TransportSymbolStyle.waveCurve.1, TransportSymbolStyle.waveCurve.2, TransportSymbolStyle.waveCurve.3)
        view.layer?.add(anim, forKey: "waveFade")
    }

    private func animateStaticBodySlash(appearing: Bool, parts: TransportGlyphs.SpeakerParts, duration: TimeInterval, token: UInt64) {
        slashShown = appearing
        let tintAlpha = storedTint?.alphaComponent ?? 1
        CATransaction.begin(); CATransaction.setDisableActions(true)
        current.alphaValue = tintAlpha
        outgoing.alphaValue = tintAlpha
        CATransaction.commit()

        let midPoint = CGPoint(
            x: (parts.slashStart.x + parts.slashEnd.x) / 2,
            y: (parts.slashStart.y + parts.slashEnd.y) / 2
        )
        let span = TransportSymbolStyle.wipeSpan

        // Top-left half-plane reveals the pre-cutout body (`outgoing`); bottom-right half-plane keeps intact body (`current`).
        let extent = TransportSymbolStyle.maskHalfExtent
        func mask(_ points: [CGPoint]) -> CAShapeLayer {
            let shape = CAShapeLayer()
            shape.bounds = CGRect(x: -extent, y: -extent, width: extent * 2, height: extent * 2)
            shape.fillColor = NSColor.black.cgColor
            let path = CGMutablePath()
            path.move(to: points[0])
            for point in points.dropFirst() { path.addLine(to: point) }
            path.closeSubpath(); shape.path = path
            return shape
        }
        let topLeftMask = mask([CGPoint(x: -extent, y: extent), CGPoint(x: extent, y: extent), CGPoint(x: -extent, y: -extent)])
        let bottomRightMask = mask([CGPoint(x: extent, y: extent), CGPoint(x: extent, y: -extent), CGPoint(x: -extent, y: -extent)])

        let startPos = appearing
            ? CGPoint(x: midPoint.x - span * TransportSymbolStyle.wipeTravel, y: midPoint.y + span * TransportSymbolStyle.wipeTravel)
            : CGPoint(x: midPoint.x + span * TransportSymbolStyle.wipeTravel, y: midPoint.y - span * TransportSymbolStyle.wipeTravel)
        let endPos = appearing
            ? CGPoint(x: midPoint.x + span * TransportSymbolStyle.wipeTravel, y: midPoint.y - span * TransportSymbolStyle.wipeTravel)
            : CGPoint(x: midPoint.x - span * TransportSymbolStyle.wipeTravel, y: midPoint.y + span * TransportSymbolStyle.wipeTravel)

        outgoing.layer?.mask = topLeftMask
        current.layer?.mask = bottomRightMask

        let timing = CAMediaTimingFunction(name: .easeOut)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        topLeftMask.position = endPos
        bottomRightMask.position = endPos
        slashShape.opacity = 1
        slashShape.strokeEnd = appearing ? 1 : 0
        CATransaction.commit()

        let move = CABasicAnimation(keyPath: "position")
        move.fromValue = NSValue(point: startPos)
        move.toValue = NSValue(point: endPos)
        move.duration = duration
        move.timingFunction = timing
        topLeftMask.add(move, forKey: "slashWipe")
        bottomRightMask.add(move, forKey: "slashWipe")

        let strokeAnim = CABasicAnimation(keyPath: "strokeEnd")
        strokeAnim.fromValue = appearing ? 0.0 : 1.0
        strokeAnim.toValue = appearing ? 1.0 : 0.0
        strokeAnim.duration = duration
        strokeAnim.timingFunction = timing
        slashShape.add(strokeAnim, forKey: "slashStroke")

        let cleanup = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.cascadeToken == token else { return }
                self.current.layer?.mask = nil
                self.outgoing.layer?.mask = nil
                CATransaction.begin(); CATransaction.setDisableActions(true)
                self.current.alphaValue = appearing ? 0 : (self.storedTint?.alphaComponent ?? 1)
                self.outgoing.alphaValue = appearing ? (self.storedTint?.alphaComponent ?? 1) : 0
                self.slashShape.opacity = appearing ? 1 : 0
                CATransaction.commit()
            }
        }
        cascadeWorkItems.append(cleanup)
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: cleanup)
    }

    override func layout() {
        super.layout()
        if transition == .crossfade {
            if bounds.width > 0, bounds.height > 0 {
                if speakerLevelActive >= 0, let parts = TransportGlyphs.speakerParts(pointSize: TransportSymbolStyle.speakerPointSize, canvas: bounds.size) {
                    ensureSpeakerLayers(parts: parts, canvas: bounds.size)
                }
            } else {
                for view in [current, outgoing] {
                    view.frame = bounds
                    view.imageAlignment = .alignBottomLeft
                }
            }
            return
        }
        for view in [current, outgoing] {
            let raw = view === current ? rawCurrent : rawOutgoing
            switch transition {
            case .system:
                view.frame = bounds
                view.imageAlignment = .alignCenter
            case .crossfade:
                break
            case .pinned:
                if let raw {
                    view.frame = NSRect(x: bounds.midX - raw.anchor.x, y: bounds.midY - raw.anchor.y,
                                        width: raw.image.size.width, height: raw.image.size.height)
                } else { view.frame = bounds }
                view.imageAlignment = .alignBottomLeft
            }
        }
    }

    func setSymbol(_ name: String, image: NSImage?, animated: Bool) {
        cancelCascade()
        if transition == .crossfade && name.hasPrefix("speaker") {
            let level = SpeakerTransition.level(of: name)
            setSpeakerCascade(from: speakerLevelActive, to: level, pointSize: TransportSymbolStyle.speakerPointSize, animated: animated && speakerLevelActive >= 0)
            return
        }
        speakerLevelActive = -1
        for w in waveViews { w.alphaValue = 0 }
        slashShape.opacity = 0
        let oldAnchor = currentAnchor
        let oldRaw = rawCurrent
        let usesAnchor = transition != .system
        let resolved = usesAnchor ? image.map { TransportGlyphs.glyph(name, image: $0) } : nil
        let rawImage = resolved?.image ?? image
        currentAnchor = resolved?.anchor ?? .zero
        rawCurrent = rawImage.map { (name, $0, currentAnchor) }
        symbol = name
        needsLayout = true
        guard animated, current.image != nil, let rawImage, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            if #available(macOS 14, *) { current.removeAllSymbolEffects() }
            current.layer?.removeAllAnimations(); outgoing.layer?.removeAllAnimations()
            rawOutgoing = nil; outgoing.image = nil; current.image = rawImage
            if usesAnchor { layoutSubtreeIfNeeded() }
            applyTint(); return
        }
        if usesAnchor {
            outgoingAnchor = oldAnchor
            rawOutgoing = oldRaw
            outgoing.image = current.image; outgoing.contentTintColor = current.contentTintColor
            current.image = rawImage
            needsLayout = true; layoutSubtreeIfNeeded()
            let alpha = tint?.alphaComponent ?? 1
            CATransaction.begin(); CATransaction.setDisableActions(true)
            outgoing.alphaValue = 0; current.alphaValue = alpha
            CATransaction.commit()
            for (view, from, to) in [(outgoing, alpha, CGFloat(0)), (current, CGFloat(0), alpha)] {
                let fade = CABasicAnimation(keyPath: "opacity"); fade.fromValue = from; fade.toValue = to
                fade.duration = TransportSymbolStyle.crossfade; fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
                view.layer?.add(fade, forKey: "symbolCrossfade")
            }
            return
        }
        if #available(macOS 15, *) {
            // This automatically gains SF Symbols' Draw transitions on macOS 26.
            current.setSymbolImage(rawImage, contentTransition: .replace.magic(fallback: .replace), options: .speed(TransportSymbolStyle.symbolSpeed))
        } else if #available(macOS 14, *) {
            current.setSymbolImage(rawImage, contentTransition: .replace, options: .speed(TransportSymbolStyle.symbolSpeed))
        } else { current.image = rawImage }
    }
}
#endif
