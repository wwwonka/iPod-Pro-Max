#if canImport(AppKitBackend)
import Foundation

/// Shared timing for monochrome symbol hover, including mute and inline actions.
enum SymbolInteraction {
    static let hoverFadeIn: TimeInterval = 0.18
    static let hoverFadeOut: TimeInterval = 0.16
}
#endif
