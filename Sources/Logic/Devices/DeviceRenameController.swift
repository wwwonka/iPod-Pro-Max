import Foundation
import iPodKit
import DeviceKit

/// Owns a rename across page changes and the volume's brief unmount/remount.
@MainActor
public final class DeviceRenameController {
    private let transfer: MusicTransfer, cache: DevicePageCache
    private(set) var active: [String: IPodDevice] = [:]
    /// Asks, once, to allow the helper that renames FAT32 volumes; the app sets it where the OS needs it.
    public var requestApproval: (@Sendable () -> VolumeRenamer.ApprovalDecision)?
    var refreshDevices: (() async -> Void)?

    init(transfer: MusicTransfer, cache: DevicePageCache) {
        self.transfer = transfer
        self.cache = cache
    }

    func retainingActive(in found: [IPodDevice]) -> [IPodDevice] {
        found.filter { active[$0.id] == nil } + Array(active.values)
    }

    public func rename(_ device: IPodDevice, to name: String) async throws {
        guard active[device.id] == nil, transfer.beginEject(device) else {
            throw DeviceName.RenameFailure("Wait for the current iPod operation before renaming it.")
        }
        active[device.id] = device
        defer { active[device.id] = nil; transfer.endEject(device) }
        try await cache.flush(device)
        let requestApproval = requestApproval
        do {
            _ = try await Task.detached(priority: .utility) {
                try VolumeRenamer.validate(name, on: device)
                return try DeviceName.rename(device, to: name) {
                    try VolumeRenamer.rename($0, to: $1, requestApproval: requestApproval)
                }
            }.value
            cache.renamed(device, to: name)
            active[device.id] = nil
            await refreshDevices?()
        } catch {
            cache.invalidate(device)
            active[device.id] = nil
            await refreshDevices?()
            throw error
        }
    }
}
