import Foundation
import iPodKit
import MediaKit
import SwiftCrossUI

#if canImport(AppKitBackend)
import AppKit
import AppKitBackend

    /// The main view's own surface: frosted glass, lighter than the sidebar's, following light and
    /// dark mode. Blurs what is behind the window and keeps its state when another app comes forward.
    struct WindowBackground: NSViewRepresentable {
        /// Round the left side only (the sidebar's panel).
        var leftRounded = false
        func makeNSView(context: Context) -> FrostedSurface { FrostedSurface(leftRounded: leftRounded) }
        func updateNSView(_ view: FrostedSurface, context: Context) {}
    }
#endif

#if !canImport(AppKitBackend)
    /// The content background of macOS (`controlBackgroundColor`); the native one follows the
    /// system on macOS.
    struct WindowBackground: View {
        var body: some View {
            Color.adaptive(light: Color(white: 1, opacity: 0.50), dark: Color(white: 0, opacity: 0.50))
        }
    }
#endif
