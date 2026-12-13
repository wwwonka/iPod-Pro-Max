#if canImport(AppKit)
import AppKit

/// The Dock icon follows the app's appearance: `AppIcon-Dark.icns` (in the bundle's Resources)
/// in dark mode, the bundle's own icon in light mode. Reacts to appearance changes, no polling.
@MainActor
final class AppIconAppearance {
    static let shared = AppIconAppearance()
    private var observation: NSKeyValueObservation?
    private lazy var darkIcon: NSImage? = Bundle.main.url(forResource: "AppIcon-Dark", withExtension: "icns")
        .flatMap(NSImage.init(contentsOf:))
    private var showingDark: Bool?

    func start() {
        guard observation == nil else { return }
        observation = NSApplication.shared.observe(\.effectiveAppearance, options: [.initial, .new]) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    private func refresh() {
        let dark = NSApplication.shared.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        guard dark != showingDark else { return }
        showingDark = dark
        // nil puts back the bundle's icon.
        NSApplication.shared.applicationIconImage = dark ? darkIcon : nil
    }
}
#endif
