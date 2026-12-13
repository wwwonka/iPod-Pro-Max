#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import Foundation
import iPodKit
import SwiftCrossUI

/// `IPPM_SNAPSHOT=<file.png>`: saves the window as the app draws it, then quits. Lets the UI be
/// checked without screen-recording permission. `IPPM_SNAPSHOT_COLLAPSED=1` hides the sidebar first.
@MainActor
func snapshotIfRequested(_ window: NSWindow) {
    let env = ProcessInfo.processInfo.environment
    guard let path = env["IPPM_SNAPSHOT"] else { return }
    Task { @MainActor in
        let delay = env["IPPM_SNAPSHOT_DELAY"].flatMap(Double.init) ?? 1.5
        try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        if env["IPPM_SNAPSHOT_COLLAPSED"] != nil {
            MacChrome.shared.toggleSidebar()
            try? await Task.sleep(nanoseconds: 600_000_000)
        }
        // Switch key windows after launch has finished; the backend otherwise takes
        // the key back while initially presenting its window.
        var inactiveCompanion: NSWindow?
        if env["IPPM_FRONT"] == "inactive" {
            let companion = NSWindow(contentRect: NSRect(x: 1400, y: 120, width: 160, height: 120),
                                     styleMask: [.titled], backing: .buffered, defer: false)
            companion.makeKeyAndOrderFront(nil)
            inactiveCompanion = companion
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        defer { withExtendedLifetime(inactiveCompanion) {} }
        if env["IPPM_SNAPSHOT_UNDER_TOOLBAR"] != nil, let content = window.contentView {
            @MainActor func prepare(_ view: NSView) {
                if let scroll = view as? NSScrollView, scroll.contentInsets.top > 0 {
                    scroll.contentView.setBoundsOrigin(.zero)
                    scroll.reflectScrolledClipView(scroll.contentView)
                }
                for child in view.subviews { prepare(child) }
            }
            prepare(content)
            content.displayIfNeeded()
            let hold = env["IPPM_SNAPSHOT_UNDER_TOOLBAR"].flatMap(Double.init) ?? 0.1
            try? await Task.sleep(nanoseconds: UInt64(max(0, hold) * 1_000_000_000))
        }
        guard let view = window.contentView?.superview,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        NSApp.terminate(nil)
    }
}
#endif
