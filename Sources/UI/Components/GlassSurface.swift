import Foundation
import SwiftCrossUI

#if canImport(AppKitBackend)
import AppKit
import AppKitBackend

struct GlassSurface: NSViewRepresentable {
    var floating = false
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.wantsLayer = true
        view.state = .active  // the glass stays when another app comes forward
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = floating ? .popover : .sidebar
        view.blendingMode = floating ? .withinWindow : .behindWindow
        view.layer?.cornerRadius = floating ? 22 : 0
        view.layer?.masksToBounds = floating
    }
}
#endif

#if !canImport(AppKitBackend)
struct GlassSurface: View {
    var floating = false
    var body: some View {
        Color.adaptive(light: Color(white: 0.94), dark: Color(white: 0.17)).opacity(floating ? 0.94 : 0.72)
    }
}
#endif
