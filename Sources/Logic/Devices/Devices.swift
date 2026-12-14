import DeviceKit
import Foundation
import iPodKit

/// The mounted iPods, from DeviceKit (the same detection as the CLI), plus the folder the app was
/// started from when it looks like one (`Build/`, see PortableRoot). Touches the disk: call it off
/// the main thread.
public func connectedIPods() -> [IPodDevice] {
    let benchmarkFolder = ProcessInfo.processInfo.environment["IPPM_BENCH_DEVICES"] != nil
        ? ProcessInfo.processInfo.environment["IPPM_BENCH_DEVICE_FOLDER"] : nil
    var found = DeviceScanner.scan(simulatedFolders: benchmarkFolder.map { [URL(fileURLWithPath: $0)] } ?? [])
    if let simulated = PortableRoot.simulatedIPod(besides: found) { found.append(simulated) }
    return found.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
}

/// Calls `update` with the mounted iPods now, then each time a volume is mounted, unmounted or
/// renamed. Waits on the OS's notifications (DeviceKit's `VolumeWatcher`): nothing runs in between.
@MainActor public func watchIPods(_ update: @escaping @MainActor ([IPodDevice]) -> Void) async {
    let refresh: @MainActor () async -> Void = {
        let found = await Task.detached(priority: .utility) { connectedIPods() }.value
        update(DeviceRenameController.shared.retainingActive(in: found))
    }
    DeviceRenameController.shared.refreshDevices = refresh
    defer { DeviceRenameController.shared.refreshDevices = nil }
    await refresh()
    for await _ in VolumeWatcher.changes() {
        await refresh()
    }
}

/// The eject button's glyph color on GTK and WinUI, as in the Finder's sidebar: dim at rest,
/// brighter under the pointer, white (near black in light mode) while pressed. The dark values are
/// the Finder's, measured on screen; macOS itself uses the system label colors they come from.
public enum EjectButtonState {
    case normal, hover, pressed
}

/// What's behind the button: nothing, the gray selection (sidebar not focused), or the accent one.
public enum EjectButtonBackground {
    case plain, selected, accent
}

public func ejectButtonRGB(_ state: EjectButtonState, dark: Bool, on background: EjectButtonBackground = .plain) -> (r: UInt8, g: UInt8, b: UInt8) {
    switch (background, state, dark) {
    case (.accent, .normal, _): return (0xE6, 0xE6, 0xE6)
    case (.accent, _, _): return (0xFF, 0xFF, 0xFF)
    // The gray selection is as dark as the button at rest: lighter, so it still shows.
    case (.selected, .normal, true): return (0x8E, 0x8E, 0x93)
    case (.selected, .hover, true): return (0xC7, 0xC7, 0xCC)
    case (.selected, .normal, false): return (0x8E, 0x8E, 0x93)
    case (.selected, .hover, false): return (0x5A, 0x5A, 0x5E)
    case (_, .normal, true): return (0x49, 0x49, 0x49)
    case (_, .hover, true): return (0x9F, 0xA4, 0xB9)
    case (_, .pressed, true): return (0xFF, 0xFF, 0xFF)
    case (_, .normal, false): return (0xAE, 0xAE, 0xAE)
    case (_, .hover, false): return (0x76, 0x76, 0x76)
    case (_, .pressed, false): return (0x23, 0x23, 0x23)
    }
}
