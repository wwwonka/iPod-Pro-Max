import Foundation
import iPodKit
import DeviceKit

/// Owns a rename across page changes and the volume's brief unmount/remount.
@MainActor
final class DeviceRenameController {
    static let shared = DeviceRenameController()
    private(set) var active: [String: IPodDevice] = [:]
    var refreshDevices: (() async -> Void)?

    func retainingActive(in found: [IPodDevice]) -> [IPodDevice] {
        found.filter { active[$0.id] == nil } + Array(active.values)
    }

    func rename(_ device: IPodDevice, to name: String) async throws {
        guard active[device.id] == nil, MusicTransfer.shared.beginEject(device) else {
            throw DeviceName.RenameFailure("Wait for the current iPod operation before renaming it.")
        }
        active[device.id] = device
        defer { active[device.id] = nil; MusicTransfer.shared.endEject(device) }
        try await DevicePageCache.shared.flush(device)
        #if os(macOS)
        let helper = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("FAT32LabelHelper")
            ?? URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("FAT32LabelHelper")
        #endif
        do {
            _ = try await Task.detached(priority: .utility) {
                #if os(macOS)
                if !device.isSimulated { try MacVolumeRename.validateName(name, on: device) }
                #endif
                return try DeviceName.rename(device, to: name) { dev, name in
                    #if os(macOS)
                    return try MacVolumeRename.rename(
                        dev,
                        to: name,
                        helper: helper,
                        requestDaemonApproval: DeviceRenameApprovalMac.requestApproval
                    )
                    #else
                    throw DeviceName.RenameFailure("Volume renaming is not available on this platform yet.")
                    #endif
                }
            }.value
            DevicePageCache.shared.renamed(device, to: name)
            active[device.id] = nil
            await refreshDevices?()
        } catch {
            DevicePageCache.shared.invalidate(device)
            active[device.id] = nil
            await refreshDevices?()
            throw error
        }
    }
}
