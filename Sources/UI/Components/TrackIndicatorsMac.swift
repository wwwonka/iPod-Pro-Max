import AppLogic
#if canImport(AppKitBackend)
import AppKit

/// Four bands of the existing cached stereo analysis, with no decoder or per-row timer.
@MainActor final class SongAudioBars: NSView {
    var levels: [Float] = [0, 0, 0, 0] { didSet { needsDisplay = true } }
    var tint: NSColor = .controlAccentColor { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        tint.setFill()
        for index in 0..<4 {
            let height = 2 + CGFloat(max(0, min(1, levels[index]))) * max(0, bounds.height - 2)
            NSBezierPath(roundedRect: NSRect(x: CGFloat(index) * 4, y: 0, width: 2, height: height), xRadius: 1, yRadius: 1).fill()
        }
    }
}

@MainActor func songAudioBarLevels(at position: Double) -> [Float] {
    let levels = PlayerDisplayController.shared.spectrum?.levels(at: position)
        ?? [Float](repeating: 0, count: 32)
    let time = ProcessInfo.processInfo.systemUptime
    return (0..<4).map { group in
        let bands = (group * 4)..<(group * 4 + 4)
        let energy = bands.map { max(levels[$0], levels[$0 + 16]) }.reduce(0, +) / Float(bands.count)
        let phase = time * 4.2 + Double(group) * 1.8
        let breathing = 0.40 + 0.19 * sin(phase) + 0.045 * sin(time * 5.6 + Double(group))
        return Float(breathing) + energy * 0.12
    }
}

@MainActor
func trackSelectionColor(emphasized: Bool) -> NSColor {
    emphasized
        ? .selectedContentBackgroundColor.withAlphaComponent(0.85)
        : .labelColor.withAlphaComponent(0.11)
}

/// The card behind a song: a tint on every other row, the selection color on selected ones. A layer
/// rather than `draw(_:)`, so a page full of new rows costs no CPU drawing. A selected card next to
/// another selected one runs past the row, which cuts it: no rounded corners between them.
/// `cardLayer` is the row's cut-out; the tinted card is the layer inside it.
@MainActor
func syncSongCardLayer(
    _ cardLayer: CALayer,
    in view: NSView,
    rect: NSRect,
    cornerRadius: CGFloat,
    isCard: Bool,
    selected: Bool,
    emphasized: Bool,
    joinsAbove: Bool,
    joinsBelow: Bool
) {
    let saved = NSAppearance.current
    NSAppearance.current = view.effectiveAppearance
    let color = selected ? trackSelectionColor(emphasized: emphasized) : .labelColor.withAlphaComponent(isCard ? 0.035 : 0)
    let fill = color.cgColor
    NSAppearance.current = saved

    var rect = rect
    if selected, joinsAbove { rect.size.height += cornerRadius }
    if selected, joinsBelow { rect.origin.y -= cornerRadius; rect.size.height += cornerRadius }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    let card = cardLayer.sublayers?.first ?? {
        let card = CALayer()
        cardLayer.addSublayer(card)
        cardLayer.masksToBounds = true
        return card
    }()
    cardLayer.frame = view.bounds
    card.frame = rect
    card.cornerRadius = cornerRadius
    card.backgroundColor = fill
    CATransaction.commit()
}

@MainActor
func syncHoverCardLayer(
    _ hoverLayer: CALayer,
    in view: NSView,
    rect: NSRect,
    cornerRadius: CGFloat,
    hovered: Bool,
    selected: Bool,
    animated: Bool
) {
    let saved = NSAppearance.current
    NSAppearance.current = view.effectiveAppearance
    let bgColor = NSColor.labelColor.withAlphaComponent(0.085).cgColor
    NSAppearance.current = saved

    let targetOpacity: Float = (hovered && !selected) ? 1 : 0
    let current = hoverLayer.presentation()?.opacity ?? hoverLayer.opacity
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    hoverLayer.frame = rect
    hoverLayer.cornerRadius = cornerRadius
    if #available(macOS 10.15, *) { hoverLayer.cornerCurve = .continuous }
    hoverLayer.backgroundColor = bgColor
    hoverLayer.opacity = targetOpacity
    CATransaction.commit()
    guard animated, abs(current - targetOpacity) > 0.001,
          !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
    let fade = CABasicAnimation(keyPath: "opacity")
    fade.fromValue = current
    fade.toValue = targetOpacity
    fade.duration = targetOpacity > 0 ? 0.07 : 0.13
    fade.timingFunction = CAMediaTimingFunction(name: targetOpacity > 0 ? .easeOut : .easeInEaseOut)
    hoverLayer.add(fade, forKey: "hoverFade")
}

@MainActor
func updateTrackLeadingIndicator(
    number: NSTextField,
    play: NSImageView,
    bars: SongAudioBars,
    isCurrent: Bool,
    isPlaying: Bool,
    hovered: Bool,
    unavailable: Bool = false,
    symbolSize: CGFloat,
    soft: NSColor,
    playTint: NSColor,
    barsAccent: NSColor,
    animated: Bool
) {
    let showBars = !unavailable && isCurrent && isPlaying && !hovered
    // Apple Music shows no speaker on a paused current track: the number comes back.
    let showSpeaker = false
    let showIcon = !unavailable && (hovered || showSpeaker)
    let showNumber = !showIcon && !showBars
    let symbolName = showSpeaker ? "speaker.fill" : (isCurrent && isPlaying ? "pause.fill" : "play.fill")
    let nextToolTip = (isCurrent && isPlaying && hovered) ? "Pause" : "Play"
    let symbolChanged = play.identifier?.rawValue != symbolName
    let wasNumberVisible = !number.isHidden
    let wasIconVisible = !play.isHidden
    let isNumberToPlayHoverToggle = !isCurrent && ((wasNumberVisible && showIcon) || (wasIconVisible && showNumber))
    let allowFade = animated && !isNumberToPlayHoverToggle

    func transition(_ view: NSView) {
        guard allowFade, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        view.wantsLayer = true
        let fade = CATransition()
        fade.type = .fade
        fade.duration = 0.15
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        view.layer?.add(fade, forKey: kCATransition)
    }

    if number.isHidden != !showNumber {
        transition(number)
        number.isHidden = !showNumber
    }
    if bars.isHidden != !showBars {
        transition(bars)
        bars.isHidden = !showBars
    }
    if play.isHidden != !showIcon || symbolChanged {
        transition(play)
        play.isHidden = !showIcon
        play.image = symbol(symbolName, size: symbolSize, weight: .bold)
        play.identifier = NSUserInterfaceItemIdentifier(symbolName)
        play.toolTip = nextToolTip
    }
    bars.tint = barsAccent
    number.textColor = soft
    play.contentTintColor = playTint
}
#endif
