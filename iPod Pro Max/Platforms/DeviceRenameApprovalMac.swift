#if os(macOS)
import AppKit
import ServiceManagement
import DeviceKit

enum DeviceRenameApprovalMac {
    /// Prompts once on the main thread when the background helper still requires Login Items approval.
    @Sendable
    static func requestApproval() -> FAT32HelperService.ApprovalDecision {
        guard #available(macOS 13.0, *) else { return .usePasswordInstead }
        return DispatchQueue.main.sync {
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = "Enable Touch ID for iPod Renaming"
            alert.informativeText = "Allow iPod Pro Max once under Login Items & Extensions so future FAT32 volume renames can use Touch ID instead of your password."
            alert.addButton(withTitle: "Open Login Items")
            alert.addButton(withTitle: "Use Password Instead")
            alert.addButton(withTitle: "Cancel")
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                SMAppService.openSystemSettingsLoginItems()
                return .openedSettings
            case .alertSecondButtonReturn:
                return .usePasswordInstead
            default:
                return .cancelled
            }
        }
    }
}
#endif
