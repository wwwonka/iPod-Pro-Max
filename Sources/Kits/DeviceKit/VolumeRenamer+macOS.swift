#if os(macOS)
import Foundation
import Darwin
import LocalAuthentication
import Security
import ServiceManagement
import CMacAuth
import iPodKit

public enum FAT32HelperService {
    public static let serviceName = "com.ipodpromax.fat32helper"
    public static let plistName = "com.ipodpromax.fat32helper.plist"
    public static let appBundleID = "com.ipodpromax.proto"

    public enum ApprovalDecision: Sendable {
        case openedSettings
        case usePasswordInstead
        case cancelled
    }

    public static func currentSigningTeamID() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var infoCF: CFDictionary?
        let flags = SecCSFlags(rawValue: 1 << 1) // kSecCSSigningInformation
        guard SecCodeCopySigningInformation(staticCode, flags, &infoCF) == errSecSuccess,
              let info = infoCF as? [String: Any] else { return nil }
        let teamID = info[kSecCodeInfoTeamIdentifier as String] as? String
        return (teamID?.isEmpty == false) ? teamID : nil
    }

    public static func clientCodeSigningRequirement(teamID: String) -> String {
        "identifier \"\(appBundleID)\" and anchor apple generic and certificate leaf[subject.OU] = \"\(teamID)\""
    }
}

@objc public protocol FAT32HelperXPCProtocol {
    func renameVolume(payload: Data, reply: @escaping (String?) -> Void)
}

/// A one-shot helper request. Identity is checked again after authorization, before unmounting.
public struct FAT32RenameRequest: Codable, Sendable {
    public var deviceID: String
    public var mountPath: String
    public var volumeUUID: String
    public var name: String
    public init(deviceID: String, mountPath: String, volumeUUID: String, name: String) {
        self.deviceID = deviceID; self.mountPath = mountPath; self.volumeUUID = volumeUUID; self.name = name
    }
}

public enum MacVolumeRename {
    public static func inputRules(for device: IPodDevice) -> DeviceNameInputRules {
        guard !device.isSimulated else { return .general }
        var status = statfs()
        guard statfs(device.mountPoint.path, &status) == 0 else { return .general }
        let type = withUnsafePointer(to: &status.f_fstypename) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MFSTYPENAMELEN)) { String(cString: $0) }
        }
        return type == "msdos" ? .fat : .general
    }
    public typealias Failure = DeviceName.RenameFailure
    @discardableResult
    private static func run(_ program: String, _ arguments: [String]) throws -> Data {
        let process = Process(); process.executableURL = URL(fileURLWithPath: program); process.arguments = arguments
        let out = Pipe(); process.standardOutput = out; process.standardError = out
        try process.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw Failure(String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return data
    }
    private static func info(_ target: String) throws -> [String: Any] {
        let data = try run("/usr/sbin/diskutil", ["info", "-plist", target])
        guard let result = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { throw Failure("Disk information is unavailable.") }
        return result
    }

    /// Validate a FAT name before the database is touched. Identity is rechecked during rename.
    public static func validateName(_ name: String, on device: IPodDevice) throws {
        let disk = try info(device.mountPoint.path)
        if disk["FilesystemType"] as? String == "msdos" {
            guard disk["FilesystemName"] as? String == "MS-DOS FAT32" else {
                throw Failure("Case-preserving renaming currently requires FAT32, not FAT12 or FAT16.")
            }
            _ = try FAT32VolumeLabel.encoded(name)
        }
    }

    /// Synchronous, blocking I/O: call off the main actor. Returns the volume's mount point.
    public static func rename(
        _ device: IPodDevice,
        to name: String,
        helper: URL,
        requestDaemonApproval: (@Sendable () -> FAT32HelperService.ApprovalDecision)? = nil
    ) throws -> URL {
        let disk = try info(device.mountPoint.path)
        guard let id = disk["DeviceIdentifier"] as? String, let uuid = disk["VolumeUUID"] as? String,
              disk["Internal"] as? Bool == false,
              disk["MountPoint"] as? String == device.mountPoint.path else { throw Failure("Only a mounted external iPod can be renamed.") }
        if disk["VolumeName"] as? String == name { return device.mountPoint }
        let fs = disk["FilesystemName"] as? String ?? ""
        guard fs == "MS-DOS FAT32" else {
            if disk["FilesystemType"] as? String == "msdos" { throw Failure("Case-preserving renaming currently requires FAT32, not FAT12 or FAT16.") }
            try run("/usr/sbin/diskutil", ["renameVolume", id, name])
            guard let path = try info(id)["MountPoint"] as? String, !path.isEmpty else { throw Failure("The renamed volume is not mounted.") }
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        _ = try FAT32VolumeLabel.encoded(name)
        let request = FAT32RenameRequest(deviceID: id, mountPath: device.mountPoint.path, volumeUUID: uuid, name: name)
        let rawPath = "/dev/r" + id
        if Darwin.access(rawPath, R_OK | W_OK) == 0 {
            do {
                try unmountWriteAndRemount(request)
            } catch let error as Failure {
                throw error
            } catch {
                let after = try? info(id)
                let changed = after == nil || after?["VolumeName"] as? String == name
                throw Failure(error.localizedDescription, volumeNameMayHaveChanged: changed)
            }
        } else {
            do {
                try performElevatedRename(request, helper: helper, requestDaemonApproval: requestDaemonApproval)
            } catch let error as Failure {
                let after = try? info(id)
                let changed = after == nil || after?["VolumeName"] as? String == name
                throw Failure(error.localizedDescription, volumeNameMayHaveChanged: changed)
            } catch {
                let after = try? info(id)
                let changed = after == nil || after?["VolumeName"] as? String == name
                throw Failure(error.localizedDescription, volumeNameMayHaveChanged: changed)
            }
        }
        let after = try info(id)
        guard after["VolumeName"] as? String == name,
              let path = after["MountPoint"] as? String, !path.isEmpty else {
            throw Failure("The disk was remounted, but its name could not be verified.", volumeNameMayHaveChanged: true)
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    private static func isDaemonServiceAvailableInBundle() -> Bool {
        guard #available(macOS 13.0, *) else { return false }
        guard Bundle.main.bundleIdentifier == FAT32HelperService.appBundleID else { return false }
        let plistURL = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Library/LaunchDaemons", isDirectory: true)
            .appendingPathComponent(FAT32HelperService.plistName)
        guard FileManager.default.fileExists(atPath: plistURL.path) else { return false }
        return FAT32HelperService.currentSigningTeamID() != nil
    }

    private static func performElevatedRename(
        _ request: FAT32RenameRequest,
        helper: URL,
        requestDaemonApproval: (@Sendable () -> FAT32HelperService.ApprovalDecision)?
    ) throws {
        if #available(macOS 13.0, *), isDaemonServiceAvailableInBundle() {
            let service = SMAppService.daemon(plistName: FAT32HelperService.plistName)
            if service.status == .notRegistered || service.status == .notFound {
                try? service.register()
            }
            if service.status == .enabled {
                try authenticateBiometricOrPassword(reason: "rename your FAT32 iPod volume")
                switch try sendXPCHelperRequest(request) {
                case .succeeded:
                    return
                case .failed(let message):
                    throw Failure(message)
                case .connectionBroken:
                    try? service.unregister()
                    try? service.register()
                    if service.status == .enabled,
                       case .succeeded = try sendXPCHelperRequest(request) {
                        return
                    }
                }
            }
            if service.status == .requiresApproval, let requestDaemonApproval {
                switch requestDaemonApproval() {
                case .openedSettings:
                    throw Failure("Allow iPod Pro Max in System Settings > Login Items & Extensions to use Touch ID, then try again.")
                case .cancelled:
                    throw Failure("Authorization was cancelled.")
                case .usePasswordInstead:
                    break
                }
            }
        }
        try runStagedAuthorizedHelper(request, helper: helper)
    }

    private static func runStagedAuthorizedHelper(_ request: FAT32RenameRequest, helper: URL) throws {
        guard FileManager.default.isExecutableFile(atPath: helper.path) else {
            throw Failure("The FAT32 rename helper is missing. Rebuild the Mac app.")
        }
        // The app/helper may be installed on the iPod being unmounted. Stage its executable/runtime
        // on the Mac first; never force-unmount a disk with open media or unsaved files.
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent("ippm-rename-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: staging) }
        let staged = staging.appendingPathComponent("FAT32LabelHelper")
        try FileManager.default.copyItem(at: helper, to: staged)
        for file in try FileManager.default.contentsOfDirectory(at: helper.deletingLastPathComponent(), includingPropertiesForKeys: nil) where file.pathExtension == "dylib" {
            try FileManager.default.copyItem(at: file, to: staging.appendingPathComponent(file.lastPathComponent))
        }
        let payload = try JSONEncoder().encode(request).base64EncodedString()
        try runAuthorizedHelper(
            at: staged,
            payload: payload,
            prompt: "iPod Pro Max needs permission to rename your FAT32 iPod volume."
        )
    }

    private static func authenticateBiometricOrPassword(reason: String) throws {
        let context = LAContext()
        var authError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) else {
            throw Failure(authError?.localizedDescription ?? "Authentication is unavailable.")
        }
        final class AuthBox: @unchecked Sendable {
            var error: Failure?
        }
        let box = AuthBox()
        let semaphore = DispatchSemaphore(value: 0)
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, error in
            if !success {
                if let laError = error as? LAError,
                   laError.code == .userCancel || laError.code == .systemCancel || laError.code == .appCancel {
                    box.error = Failure("Authorization was cancelled.")
                } else {
                    box.error = Failure(error?.localizedDescription ?? "Authentication failed.")
                }
            }
            semaphore.signal()
        }
        semaphore.wait()
        if let err = box.error { throw err }
    }

    private enum XPCAttemptResult {
        case succeeded
        case failed(String)
        case connectionBroken(String)
    }

    private static func sendXPCHelperRequest(_ request: FAT32RenameRequest) throws -> XPCAttemptResult {
        let payload = try JSONEncoder().encode(request)
        let connection = NSXPCConnection(machServiceName: FAT32HelperService.serviceName, options: .privileged)
        connection.remoteObjectInterface = NSXPCInterface(with: FAT32HelperXPCProtocol.self)
        final class ReplyBox: @unchecked Sendable {
            private var result: XPCAttemptResult?
            private let lock = NSLock()
            private let semaphore = DispatchSemaphore(value: 0)

            func resolve(_ value: XPCAttemptResult) {
                lock.lock()
                let isFirst = result == nil
                if isFirst { result = value }
                lock.unlock()
                if isFirst { semaphore.signal() }
            }

            func wait() -> XPCAttemptResult {
                _ = semaphore.wait(timeout: .now() + 60)
                lock.lock()
                defer { lock.unlock() }
                return result ?? .connectionBroken("The FAT32 helper service timed out.")
            }
        }
        let box = ReplyBox()
        connection.interruptionHandler = { box.resolve(.connectionBroken("The FAT32 helper service was interrupted.")) }
        connection.invalidationHandler = { box.resolve(.connectionBroken("The FAT32 helper service could not be reached.")) }
        connection.resume()
        defer { connection.invalidate() }
        guard let proxy = connection.remoteObjectProxyWithErrorHandler({ error in
            box.resolve(.connectionBroken(error.localizedDescription))
        }) as? FAT32HelperXPCProtocol else {
            return .connectionBroken("Could not create XPC proxy for the FAT32 helper.")
        }
        proxy.renameVolume(payload: payload) { errorMessage in
            if let errorMessage, !errorMessage.isEmpty {
                box.resolve(.failed(errorMessage))
            } else {
                box.resolve(.succeeded)
            }
        }
        return box.wait()
    }

    /// Entry point for the elevated, temporary helper. No iTunesDB or unrelated files are written.
    public static func performAuthorized(_ request: FAT32RenameRequest) throws {
        guard geteuid() == 0 else { throw Failure("Administrator authorization is required to edit a FAT32 disk label.") }
        try unmountWriteAndRemount(request)
    }

    private static func mountCommandArguments(deviceID: String, mountPath: String) -> [String] {
        // Unmounting deletes `/Volumes/<oldName>`, so `diskutil mount -mountPoint` fails there;
        // letting DiskArbitration mount at `/Volumes/<newName>` works cleanly.
        if !mountPath.hasPrefix("/Volumes/") && FileManager.default.fileExists(atPath: mountPath) {
            return ["mount", "-mountPoint", mountPath, deviceID]
        }
        return ["mount", deviceID]
    }

    private static func unmountWriteAndRemount(_ request: FAT32RenameRequest) throws {
        _ = try FAT32VolumeLabel.encoded(request.name)
        guard request.deviceID.range(of: "^disk[0-9]+s[0-9]+$", options: .regularExpression) != nil else { throw Failure("A partition identifier is required.") }
        let before = try info(request.deviceID)
        guard before["DeviceIdentifier"] as? String == request.deviceID,
              before["VolumeUUID"] as? String == request.volumeUUID,
              before["MountPoint"] as? String == request.mountPath,
              before["FilesystemName"] as? String == "MS-DOS FAT32",
              before["Internal"] as? Bool == false,
              FileManager.default.fileExists(atPath: request.mountPath + "/iPod_Control") else { throw Failure("The selected external FAT32 iPod changed before renaming.") }
        let raw = URL(fileURLWithPath: "/dev/r" + request.deviceID)
        try run("/usr/sbin/diskutil", ["unmount", request.deviceID])
        var mounted = false
        let remountArgs = mountCommandArguments(deviceID: request.deviceID, mountPath: request.mountPath)
        defer { if !mounted { _ = try? run("/usr/sbin/diskutil", remountArgs) } }
        let unmounted = try info(request.deviceID)
        guard unmounted["MountPoint"] as? String == "",
              unmounted["VolumeUUID"] as? String == request.volumeUUID else { throw Failure("The iPod could not be safely unmounted.") }
        let edit = try FAT32VolumeLabel.prepare(at: raw, name: request.name)
        try FAT32VolumeLabel.apply(edit, at: raw)
        do {
            try run("/usr/sbin/diskutil", remountArgs)
            mounted = true
        } catch {
            throw Failure("The FAT32 label was changed, but remounting failed: \(error.localizedDescription). Reconnect the iPod.")
        }
    }

    private static func authorizationErrorMessage(_ status: OSStatus) -> String {
        if status == errAuthorizationCanceled {
            return "Authorization was cancelled."
        }
        if let cfStr = SecCopyErrorMessageString(status, nil) {
            return cfStr as String
        }
        return "Administrator authorization failed (error \(status))."
    }

    private static func runAuthorizedHelper(at helperURL: URL, payload: String, prompt: String) throws {
        var outputBuf = [CChar](repeating: 0, count: 4096)
        var osStatus: Int32 = 0
        let rc: Int32 = helperURL.path.withCString { toolPtr in
            payload.withCString { payloadPtr in
                prompt.withCString { promptPtr in
                    outputBuf.withUnsafeMutableBufferPointer { buf in
                        ippm_run_authorized(toolPtr, payloadPtr, promptPtr, buf.baseAddress, buf.count, &osStatus)
                    }
                }
            }
        }
        guard rc == 0 else {
            throw Failure(authorizationErrorMessage(OSStatus(osStatus)))
        }
        let output = String(cString: outputBuf).trimmingCharacters(in: .whitespacesAndNewlines)
        if output == "OK" {
            return
        }
        if output.hasPrefix("ERR:") {
            let msg = String(output.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines)
            throw Failure(msg.isEmpty ? "FAT32 volume rename failed." : msg)
        }
        throw Failure(output.isEmpty ? "The FAT32 rename helper exited without confirmation." : output)
    }
}
#endif
