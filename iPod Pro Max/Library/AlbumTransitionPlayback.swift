import Foundation

/// Temporary, session-only control while polishing the album transition. The presentation
/// backends share the rate; each drives its native animation clock without polling.
@MainActor final class AlbumTransitionPlayback {
    static let shared = AlbumTransitionPlayback()
    private(set) var rate: Double
    private var observers: [(owner: () -> AnyObject?, action: () -> Void)] = []

    init() {
        let slowmo = ProcessInfo.processInfo.environment["IPPM_QA_SLOWMO"].flatMap(Double.init)
        rate = slowmo.map { Self.clamp(1 / $0) } ?? 0.02
    }

    private static func clamp(_ rate: Double) -> Double {
        rate.isFinite ? min(1, max(0.01, rate)) : 0.02
    }
    /// Logarithmic travel gives equal room to 0.01×–0.1× and 0.1×–1×.
    var sliderValue: Double { (log10(rate) + 2) / 2 }
    var label: String { rate == 1 ? "1×" : String(format: "%.2f×", rate) }
    func setSliderValue(_ value: Double) { setRate(pow(10, min(1, max(0, value)) * 2 - 2)) }
    func setRate(_ value: Double) {
        let next = Self.clamp(value)
        guard abs(next - rate) > 0.000001 else { return }
        rate = next
        observers.removeAll { $0.owner() == nil }
        for observer in observers { observer.action() }
    }
    func observe(_ owner: AnyObject, action: @escaping () -> Void) {
        observers.removeAll { $0.owner() == nil }
        observers.append(({ [weak owner] in owner }, action))
    }
}
