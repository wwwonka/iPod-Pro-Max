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
        let requestApproval = DeviceRenameApprovalMac.requestApproval
        #else
        let requestApproval: (@Sendable () -> VolumeRenamer.ApprovalDecision)? = nil
        #endif
        do {
            _ = try await Task.detached(priority: .utility) {
                try VolumeRenamer.validate(name, on: device)
                return try DeviceName.rename(device, to: name) {
                    try VolumeRenamer.rename($0, to: $1, requestApproval: requestApproval)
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
