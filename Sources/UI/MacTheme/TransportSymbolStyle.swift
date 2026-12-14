import Foundation

/// Visual constants for toolbar transport and speaker symbol rendering and transitions.
public enum TransportSymbolStyle {
    public static let waveStep = 0.045
    public static let waveFade = 0.180
    public static let slashDuration = 0.100
    public static let muteSlashDelay = 0.025
    public static let unmuteWaveDelay = 0.72
    public static let crossfade = 0.14
    public static let slashWidth: CGFloat = 1.15
    public static let wipeSpan: CGFloat = 14
    public static let wipeTravel: CGFloat = 0.55
    public static let waveCurve: (Float, Float, Float, Float) = (0.22, 0, 0.30, 1)
    public static let speakerCanvasWidth: CGFloat = 20
    public static let speakerRasterScale: CGFloat = 4
    public static let inkRasterScale: CGFloat = 8
    public static let coneProbeWidth: CGFloat = 5.8
    public static let inkThreshold: CGFloat = 0.25
    public static let waveThreshold: CGFloat = 0.02
    public static let slashLeft: CGFloat = 0.7
    public static let slashRight: CGFloat = 7.7
    public static let slashHeight: CGFloat = 4.2
    public static let slashCutoutWidth: CGFloat = 2.45
    public static let firstWaveX: CGFloat = 6.2
    public static let secondWaveX: CGFloat = 8.3
    public static let thirdWaveX: CGFloat = 10.4
    public static let defaultCanvas = CGSize(width: 28, height: 32)
    public static let speakerPointSize = 10.0
    public static let maskHalfExtent: CGFloat = 40
    public static let opticalThreshold: CGFloat = 0.5
    public static let symbolSpeed = 3.0
}
