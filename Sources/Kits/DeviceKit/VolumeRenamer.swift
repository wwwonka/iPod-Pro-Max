import Foundation
import iPodKit

/// Renames an iPod's disk, the same call on every OS. FAT32 tools usually force capitals; here the
/// name keeps its case, because the label is written directly (`FAT32VolumeLabel`). Each OS supplies
/// the way to unmount, get the right to write the disk, and remount: on the Mac, `MacVolumeRename`
/// and the `FAT32LabelHelper` program. Windows and Linux will add theirs here, after V1.
public enum VolumeRenamer {
    /// The user's answer when the OS wants a one-time approval of the helper.
    public enum ApprovalDecision: Sendable {
        case openedSettings
        case usePasswordInstead
        case cancelled
    }

    /// What may be typed as this iPod's name, from its file system.
    public static func inputRules(for device: IPodDevice) -> DeviceNameInputRules {
        #if os(macOS)
        return MacVolumeRename.inputRules(for: device)
        #else
        return .general
        #endif
    }

    /// Checks the name against the disk before anything is written. A simulated iPod has no disk.
    public static func validate(_ name: String, on device: IPodDevice) throws {
        #if os(macOS)
        if !device.isSimulated { try MacVolumeRename.validateName(name, on: device) }
        #endif
    }

    /// Blocking disk work: call it off the main actor. Returns the volume's mount point.
    /// `requestApproval` is asked only when the OS needs the user to approve the helper.
    public static func rename(
        _ device: IPodDevice,
        to name: String,
        requestApproval: (@Sendable () -> ApprovalDecision)? = nil
    ) throws -> URL {
        #if os(macOS)
        return try MacVolumeRename.rename(device, to: name, helper: helper, requestDaemonApproval: requestApproval)
        #else
        throw DeviceName.RenameFailure("Volume renaming is not available on this platform yet.")
        #endif
    }

    #if os(macOS)
    /// The helper program, beside the app's own executable.
    private static var helper: URL {
        (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0]))
            .deletingLastPathComponent().appendingPathComponent("FAT32LabelHelper")
    }
    #endif
}
