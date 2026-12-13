import DefaultBackend
import DeviceKit
import Foundation
import iPodKit
import MediaKit
import SwiftCrossUI
#if canImport(AppKitBackend)
    import AppKit
#endif

struct SearchField: View {
    var prompt: String
    @Binding var text: String

    var body: some View {
        #if canImport(AppKitBackend)
        SearchAnchor(prompt: prompt, text: $text)
            .frame(width: 240)
        #else
        HStack(spacing: 4) {
            Symbol(name: "magnifyingglass", size: 16, pointSize: 12, tint: .secondary)
            TextField(prompt, text: $text)
        }
        .frame(width: 240)
        .titleBarControl()
        #endif
    }
}
