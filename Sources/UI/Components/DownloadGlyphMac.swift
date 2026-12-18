#if canImport(AppKitBackend)
import AppKit
import AppLogic
import MacTheme

/// Draws a `DownloadPhase`. The row or the button that holds it takes the click.
@MainActor final class DownloadGlyph: NSView {
    /// Nil shows nothing.
    var phase: DownloadPhase? { didSet { if phase != oldValue { refresh(from: oldValue) } } }
    /// Over a coloured button or a selected row: all white.
    var isOnColor = false { didSet { if isOnColor != oldValue { refresh(from: phase) } } }
    /// For assistive technologies; the mouse goes through the holder.
    var onPress: () -> Void = {}

    private let symbol = NSImageView()
    private let track = CAShapeLayer()
    private let progress = CAShapeLayer()
    private let open = CAShapeLayer()
    private let stop = CALayer()
    private var rings: [CAShapeLayer] { [track, progress, open] }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for ring in rings {
            ring.fillColor = nil
            ring.lineWidth = DownloadGlyphStyle.ringWidth
            ring.lineCap = .round
            layer?.addSublayer(ring)
        }
        open.strokeEnd = DownloadGlyphStyle.openRing
        stop.cornerRadius = DownloadGlyphStyle.stopRadius
        layer?.addSublayer(stop)
        symbol.imageScaling = .scaleNone
        addSubview(symbol)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        refresh(from: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func accessibilityPerformPress() -> Bool { onPress(); return true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    /// A layer loses its animations with its window.
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); turn() }
    override func viewDidUnhide() { super.viewDidUnhide(); turn() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); refresh(from: phase) }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        symbol.frame = bounds
        let side = CGFloat(DownloadGlyphStyle.side)
        let box = CGRect(x: (bounds.midX - side / 2).rounded(), y: (bounds.midY - side / 2).rounded(), width: side, height: side)
        // From the top, clockwise.
        let path = CGMutablePath()
        path.addArc(center: CGPoint(x: side / 2, y: side / 2), radius: (side - DownloadGlyphStyle.ringWidth) / 2,
                    startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi, clockwise: true)
        for ring in rings {
            ring.bounds = CGRect(origin: .zero, size: box.size)
            ring.position = CGPoint(x: box.midX, y: box.midY)
            ring.path = path
        }
        stop.bounds = CGRect(x: 0, y: 0, width: DownloadGlyphStyle.stopSide, height: DownloadGlyphStyle.stopSide)
        stop.position = CGPoint(x: box.midX, y: box.midY)
        CATransaction.commit()
    }

    private func refresh(from old: DownloadPhase?) {
        isHidden = phase == nil
        toolTip = phase?.help
        setAccessibilityLabel(phase?.help)
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let highlight: NSColor = isOnColor ? .white : .controlAccentColor
        let quiet = (isOnColor || dark ? NSColor.white : .black)
            .withAlphaComponent(isOnColor ? DownloadGlyphStyle.trackOpacityOnColor : DownloadGlyphStyle.trackOpacity)

        var symbolName: String?, done: Double?, connects = false, isRing = false
        switch phase {
        case nil: break
        case .downloaded: symbolName = "checkmark"
        case .offered: symbolName = "arrow.down"
        case .failed: symbolName = "exclamationmark.circle"
        case .waiting: isRing = true
        case .connecting: connects = true
        case .downloading(let fraction): isRing = true; done = fraction
        }
        symbol.isHidden = symbolName == nil
        symbol.image = symbolName.flatMap { albumSymbol($0, size: DownloadGlyphStyle.arrowSize, weight: .bold) }
        symbol.contentTintColor = phase == .offered || isOnColor ? highlight : .secondaryLabelColor

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        track.strokeColor = quiet.cgColor
        progress.strokeColor = highlight.cgColor
        open.strokeColor = isOnColor ? highlight.cgColor : NSColor.secondaryLabelColor.cgColor
        stop.backgroundColor = highlight.cgColor
        track.isHidden = !isRing
        stop.isHidden = !isRing
        progress.isHidden = done == nil
        open.isHidden = !connects
        CATransaction.commit()
        fill(to: done ?? 0, animated: phase != old && old?.isUnderWay == true)
        turn()
    }

    private func fill(to fraction: Double, animated: Bool) {
        let shown = progress.presentation()?.strokeEnd ?? progress.strokeEnd
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        progress.strokeEnd = fraction
        CATransaction.commit()
        guard animated, window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            progress.removeAnimation(forKey: "fill")
            return
        }
        let step = CABasicAnimation(keyPath: "strokeEnd")
        step.fromValue = min(shown, fraction)
        step.toValue = fraction
        step.duration = DownloadGlyphStyle.catchUp
        progress.add(step, forKey: "fill")
    }

    /// Core Animation turns it, and only while it is on screen.
    private func turn() {
        guard phase == .connecting, window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            open.removeAnimation(forKey: "turn")
            return
        }
        guard open.animation(forKey: "turn") == nil else { return }
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        turn.byValue = -2 * Double.pi
        turn.duration = DownloadGlyphStyle.turn
        turn.repeatCount = .infinity
        open.add(turn, forKey: "turn")
    }
}
#endif
