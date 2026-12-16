import AppLogic
import SwiftCrossUI

/// Cross-platform toolbar control for `.albumFilter` (hidden on macOS where `TranslucentPageHeaderBar` owns it).
struct AlbumFilterButton: View {
    var options: AlbumBrowserOptions
    var onToggleFavorites: () -> Void

    var body: some View {
        #if canImport(AppKitBackend)
        EmptyView()
        #else
        Button(action: onToggleFavorites) {
            Symbol(name: AlbumBrowserMenu.buttonSymbol, size: 20, pointSize: 15,
                   tint: options.favoritesOnly ? .primary : .secondary)
        }
        .buttonStyle(.borderless)
        .titleBarControl()
        #endif
    }
}
