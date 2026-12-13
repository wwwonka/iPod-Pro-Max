import Foundation
import Darwin
import DeviceKit

#if os(macOS)
final class FAT32XPCService: NSObject, NSXPCListenerDelegate, FAT32HelperXPCProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var activeConnections = 0

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        newConnection.exportedInterface = NSXPCInterface(with: FAT32HelperXPCProtocol.self)
        newConnection.exportedObject = self
        lock.lock()
        activeConnections += 1
        lock.unlock()
        newConnection.invalidationHandler = { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.activeConnections -= 1
            let shouldExit = self.activeConnections <= 0
            self.lock.unlock()
            if shouldExit {
                DispatchQueue.main.async { exit(0) }
            }
        }
        newConnection.resume()
        return true
    }

    func renameVolume(payload: Data, reply: @escaping (String?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let request = try JSONDecoder().decode(FAT32RenameRequest.self, from: payload)
                try MacVolumeRename.performAuthorized(request)
                reply(nil)
            } catch {
                reply(error.localizedDescription)
            }
        }
    }
}

if CommandLine.arguments.contains("--xpc-daemon") {
    guard geteuid() == 0, let teamID = FAT32HelperService.currentSigningTeamID() else {
        exit(1)
    }
    let service = FAT32XPCService()
    let listener = NSXPCListener(machServiceName: FAT32HelperService.serviceName)
    if #available(macOS 13.0, *) {
        listener.setConnectionCodeSigningRequirement(FAT32HelperService.clientCodeSigningRequirement(teamID: teamID))
    }
    listener.delegate = service
    listener.resume()
    dispatchMain()
} else {
    do {
        guard CommandLine.arguments.count == 2, let data = Data(base64Encoded: CommandLine.arguments[1]) else {
            throw MacVolumeRename.Failure("Invalid FAT32 rename request.")
        }
        try MacVolumeRename.performAuthorized(JSONDecoder().decode(FAT32RenameRequest.self, from: data))
        FileHandle.standardOutput.write(Data("OK\n".utf8))
    } catch {
        let msg = error.localizedDescription
        FileHandle.standardOutput.write(Data("ERR:\(msg)\n".utf8))
        FileHandle.standardError.write(Data("\(msg)\n".utf8))
        exit(1)
    }
}
#endif
