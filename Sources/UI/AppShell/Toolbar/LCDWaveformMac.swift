import AppLogic
#if canImport(AppKitBackend)
import AppKit
import MediaKit

/// Layered colored ribbons driven by the player's cached analysis and shared display link.
/// There is no decoder, audio tap, timer or waveform-specific clock in this view.
@MainActor final class LCDWaveform: NSView {
    private let contours = (0..<3).map { _ in CAShapeLayer() }
    private let colors = (0..<3).map { _ in CAGradientLayer() }
    private let halo = CAShapeLayer()
    private var amplitudes = PlayerReactiveWaveform.amplitudes(levels: [])
    var renderedAmplitudes: [Float] { amplitudes }
    private var pathSize = NSSize.zero
    private var phase: Float = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(halo)
        halo.lineWidth = 1
        halo.lineJoin = .round
        for (index, color) in colors.enumerated() {
            layer?.addSublayer(color)
            color.mask = contours[index]
            color.startPoint = CGPoint(x: 0, y: 0.35)
            color.endPoint = CGPoint(x: 1, y: 0.65)
            color.locations = [0, 0.36, 0.68, 1]
            contours[index].fillColor = NSColor.white.cgColor
        }
        refreshColors()
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    func update(levels: [Float], animated: Bool) {
        let next = PlayerReactiveWaveform.amplitudes(levels: levels)
        // While playing, every frame moves the wave (its lobes drift), even on unchanged levels.
        let moving = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard next != amplitudes || moving else { return }
        amplitudes = next
        phase = moving ? Float(CACurrentMediaTime().truncatingRemainder(dividingBy: 3600)) + 1 : 0
        render(animated: animated)
    }
    func suspend() { (contours + [halo]).forEach { $0.removeAllAnimations() } }
    override func layout() {
        super.layout()
        guard pathSize != bounds.size else { return }
        render(animated: false)
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); refreshColors() }
    private func refreshColors() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let cyan = NSColor(srgbRed: 0.12, green: 0.88, blue: 0.97, alpha: 1)
        let blue = NSColor(srgbRed: 0.18, green: 0.42, blue: 1, alpha: 1)
        let purple = NSColor(srgbRed: 0.62, green: 0.3, blue: 0.98, alpha: 1)
        let pink = NSColor(srgbRed: 1, green: 0.25, blue: 0.65, alpha: 1)
        let palettes = [[cyan, blue, purple, pink], [blue, purple, pink, cyan], [purple, pink, cyan, blue]]
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for index in colors.indices {
            colors[index].colors = palettes[index].map(\.cgColor)
            colors[index].opacity = [0.52, 0.58, 0.72][index]
        }
        // A translucent vector edge suggests light without a live blur or shadow filter.
        halo.fillColor = cyan.withAlphaComponent(dark ? 0.035 : 0.02).cgColor
        halo.strokeColor = cyan.withAlphaComponent(dark ? 0.05 : 0.025).cgColor
        CATransaction.commit()
    }
    private func render(animated: Bool) {
        pathSize = bounds.size
        guard bounds.width > 0, bounds.height > 0 else { return }
        // Edge to edge: from the cover to the LCD's right end.
        let inset: CGFloat = 0
        let width = max(0, bounds.width - 2 * inset)
        let height = max(0, bounds.height - 16)
        let center: CGFloat = 8 + height / 2
        let ribbons = PlayerReactiveWaveform.ribbons(amplitudes: amplitudes, phase: phase)
        let shouldAnimate = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !shouldAnimate { suspend() }
        for (ribbonIndex, ribbon) in ribbons.enumerated() {
            let contour = contours[ribbonIndex]
            let color = colors[ribbonIndex]
            let count = ribbon.count
            let upper = ribbon.enumerated().map { index, value in
                let skew = CGFloat(value) * CGFloat(ribbonIndex - 1) * height * 0.07
                return CGPoint(x: inset + CGFloat(index) / CGFloat(count - 1) * width,
                        y: center + skew + 0.5 + CGFloat(value) * height / 2)
            }
            let lower = ribbon.enumerated().reversed().map { index, value in
                let skew = CGFloat(value) * CGFloat(ribbonIndex - 1) * height * 0.07
                return CGPoint(x: inset + CGFloat(index) / CGFloat(count - 1) * width,
                        y: center + skew - 0.5 - CGFloat(value) * height / 2)
            }
            let points = upper + lower
            let path = CGMutablePath()
            let first = points[0], last = points[points.count - 1]
            path.move(to: CGPoint(x: (first.x + last.x) / 2, y: (first.y + last.y) / 2))
            for index in points.indices {
                let next = points[(index + 1) % points.count]
                path.addQuadCurve(to: CGPoint(x: (points[index].x + next.x) / 2, y: (points[index].y + next.y) / 2), control: points[index])
            }
            path.closeSubpath()
            let previous = contour.presentation()?.path ?? contour.path
            CATransaction.begin(); CATransaction.setDisableActions(true)
            color.frame = bounds
            contour.frame = bounds
            contour.path = path
            if ribbonIndex == 0 { halo.frame = bounds; halo.path = path }
            CATransaction.commit()
            if shouldAnimate, let previous {
                let animation = CABasicAnimation(keyPath: "path")
                animation.fromValue = previous; animation.toValue = path
                animation.duration = 1.0 / 30
                animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                contour.add(animation, forKey: "audioShape")
                if ribbonIndex == 0 { halo.add(animation, forKey: "audioShape") }
            }
        }
    }
    #if APP_CHECKS
    func checkReactiveRendering() {
        frame = NSRect(x: 0, y: 0, width: 400, height: 40)
        layoutSubtreeIfNeeded()
        let contour = contours[0]
        let idleHeight = contour.path!.boundingBox.height
        update(levels: Array(repeating: 1, count: 32), animated: true)
        precondition(contour.path!.boundingBox.height > idleHeight + 10, "The wave must react to audio energy")
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            precondition(contour.animation(forKey: "audioShape") != nil)
        }
        update(levels: [], animated: false)
        precondition(contour.path!.boundingBox.height <= 1.01 && contour.animationKeys()?.isEmpty != false,
                     "Silence returns to a resting line with no animation")
        precondition(colors.count == 3 && contours.allSatisfy { $0.animationKeys()?.isEmpty != false })
        log("PASS: reactive waveform responds to audio, interpolates its contour and rests without an animation")
    }
    #endif
}
#endif
