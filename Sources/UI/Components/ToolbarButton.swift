import DefaultBackend
import DeviceKit
import Foundation
import iPodKit
import MediaKit
import SwiftCrossUI
#if canImport(AppKitBackend)
    import AppKit
#endif

struct ToolbarButton: View {
    var icon: String
    var action: @MainActor @Sendable () -> Void = {}

    var body: some View {
        #if canImport(AppKitBackend)
        // The Mac toolbar keeps only the sidebar toggle and the search: no loose buttons.
        EmptyView()
        #else
        Button(action: action) {
            Symbol(name: icon, size: 20, pointSize: 15, tint: .primary)
        }
        .buttonStyle(.borderless)
        .titleBarControl()
        #endif
    }
}
