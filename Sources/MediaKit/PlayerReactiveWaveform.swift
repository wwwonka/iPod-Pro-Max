import Foundation

/// Normalized geometry for the reactive LCD wave. No audio engine or platform drawing types.
public enum PlayerReactiveWaveform {
    public static let pointCount = 64

    /// Stereo logarithmic bands from the existing cached audio analysis, merged to one contour.
    public static func amplitudes(levels: [Float]) -> [Float] {
        func value(_ index: Int) -> Float {
            guard levels.indices.contains(index), levels[index].isFinite else { return 0 }
            return min(1, max(0, levels[index]))
        }
        let bands = (0..<16).map { (value($0) + value($0 + 16)) * 0.5 }
        var result = [Float](repeating: 0, count: pointCount)
        for index in 1..<(pointCount - 1) {
            let x = Float(index) / Float(pointCount - 1)
            let position = x * 15
            let lower = Int(position), upper = min(15, lower + 1)
            let amount = position - Float(lower)
            let energy = bands[lower] + (bands[upper] - bands[lower]) * amount
            // Only the outer edges taper, so the wave spans the whole LCD with its ends pinned.
            result[index] = sqrt(energy) * edgeTaper(x)
        }
        let raw = result
        for index in 1..<(pointCount - 1) {
            result[index] = (raw[index - 1] + 2 * raw[index] + raw[index + 1]) * 0.25
        }
        return result
    }

    /// 1 across the middle, easing to 0 over the outer 12 % on each side.
    static func edgeTaper(_ x: Float) -> Float {
        let t = min(1, min(x, 1 - x) / 0.12)
        return t * t * (3 - 2 * t)
    }

    /// Three related contours, offset in frequency and softly shaped into overlapping lobes.
    /// `phase` (seconds, while playing) makes the lobes drift and swell on their own, each ribbon at
    /// its own pace, and adds a slow ripple along the wave: it stays alive between beats. Silence
    /// stays a flat line whatever the phase. Geometry stays independent of the native drawing.
    public static func ribbons(amplitudes: [Float], phase: Float = 0) -> [[Float]] {
        guard amplitudes.count > 1 else { return Array(repeating: [], count: 3) }
        let audible = amplitudes.contains { $0.isFinite && $0 > 0.02 }
        return (0..<3).map { ribbon in
            let r = Float(ribbon)
            let drift = phase * (0.55 + 0.3 * r) * (ribbon == 1 ? -1 : 1)
            let swell = phase == 0 ? 1 : 0.82 + 0.18 * sin(phase * (1.3 + 0.4 * r) + r * 2.1)
            return amplitudes.indices.map { index in
                guard index > 0, index < amplitudes.count - 1 else { return Float(0) }
                let x = Float(index) / Float(amplitudes.count - 1)
                let offset = (ribbon - 1) * 5
                let source = max(0, min(amplitudes.count - 1, index + offset))
                var value = amplitudes[source].isFinite ? max(0, min(1, amplitudes[source])) : 0
                if audible && phase != 0 {
                    let ripple = 0.5 + 0.5 * sin(x * .pi * 4 - phase * 2.2 + r * 1.7)
                    value = max(value, 0.1 * ripple * edgeTaper(x))
                }
                let lobe = 0.48 + 0.52 * abs(sin(x * .pi * 2 + r * 1.15 + drift))
                return min(1, value * lobe * swell * (1 - r * 0.16))
            }
        }
    }
}
