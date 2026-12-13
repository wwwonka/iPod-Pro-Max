import DefaultBackend
import DeviceKit
import Foundation
import iPodKit
import MediaKit
import SwiftCrossUI

/// Returns when the main thread had drained the work queued before it (the view update). On GTK
/// it waits for GLib's loop itself to go idle: dispatch's main queue is only drained by GLib now
/// and then, which would add a fixed delay unrelated to the app. On WinUI the time is taken in the
/// XAML dispatcher, at low priority, for the same reason: resuming the task adds its own delay.
@MainActor
func mainThreadIdle() async -> Date {
    #if canImport(GtkBackend)
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            let box = Unmanaged.passRetained(ContinuationBox(c)).toOpaque()
            g_idle_add_full(300, { data in  // G_PRIORITY_DEFAULT_IDLE + 100: after layout and drawing
                Unmanaged<ContinuationBox>.fromOpaque(data!).takeRetainedValue().continuation.resume()
                return 0
            }, box, nil)
        }
        return Date()
    #elseif canImport(WinUIBackend)
        // Twice: the first pass may run before XAML's layout of the update.
        let queue = WinAppSDK.DispatcherQueue.getForCurrentThread()!
        return await withCheckedContinuation { (c: CheckedContinuation<Date, Never>) in
            _ = try? queue.tryEnqueue(.low) {
                _ = try? queue.tryEnqueue(.low) { c.resume(returning: Date()) }
            }
        }
    #else
        for _ in 0..<3 {
            await withCheckedContinuation { c in DispatchQueue.main.async { c.resume() } }
        }
        return Date()
    #endif
}

#if canImport(GtkBackend)
import CGtk

    private final class ContinuationBox {
        let continuation: CheckedContinuation<Void, Never>
        init(_ c: CheckedContinuation<Void, Never>) { continuation = c }
    }
#endif
