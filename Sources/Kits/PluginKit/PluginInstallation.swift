import Foundation

// MARK: - Registry Manager (PLG-5, PLG-11, PLG-13)

public enum PluginInstallError: LocalizedError, Equatable {
    case noRoot
    case insufficientSpace
    case activeOperation(String)
    case packageError(PluginPackageError)
    case io(String)

    public var errorDescription: String? {
        switch self {
        case .noRoot: "Launch the app from the iPod to manage plug-ins."
        case .insufficientSpace: "Not enough space on the iPod."
        case .activeOperation(let name): "\(name) is currently in use."
        case .packageError(let err): err.errorDescription
        case .io(let msg): msg
        }
    }
}

/// Owns the on-disk installation transaction once the registry has stopped the running plug-in.
struct PluginInstallation {
    let pluginsDir: URL
    let persistentDataDir: URL

    func prepare(for package: VerifiedPluginPackage) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: pluginsDir, withIntermediateDirectories: true)

        if let free = SafeStorage.availableBytes(at: pluginsDir),
           free < package.totalUncompressedSize + 1_048_576 {
            throw PluginInstallError.insufficientSpace
        }
    }

    func replace(with package: VerifiedPluginPackage) throws {
        let id = package.manifest.id
        let fm = FileManager.default
        let staging = pluginsDir.appendingPathComponent(".\(id).installing", isDirectory: true)
        let dest = pluginsDir.appendingPathComponent(id, isDirectory: true)
        let oldBackup = pluginsDir.appendingPathComponent(".\(id).old", isDirectory: true)

        if fm.fileExists(atPath: staging.path) { try? fm.removeItem(at: staging) }
        if fm.fileExists(atPath: oldBackup.path) { try? fm.removeItem(at: oldBackup) }

        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            for entry in package.entries {
                let target = staging.appendingPathComponent(entry.path)
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try entry.data.write(to: target, options: .atomic)
                #if !os(Windows)
                try? fm.setAttributes([.posixPermissions: NSNumber(value: entry.unixPermissions)], ofItemAtPath: target.path)
                #endif
            }

            SafeStorage.prepareInstalledExecutables(in: staging, manifest: package.manifest)

            if fm.fileExists(atPath: dest.path) {
                try fm.moveItem(at: dest, to: oldBackup)
            }
            do {
                try fm.moveItem(at: staging, to: dest)
            } catch {
                if fm.fileExists(atPath: oldBackup.path), !fm.fileExists(atPath: dest.path) {
                    try? fm.moveItem(at: oldBackup, to: dest)
                }
                throw error
            }
            if fm.fileExists(atPath: oldBackup.path) {
                try? fm.removeItem(at: oldBackup)
            }
        } catch {
            try? fm.removeItem(at: staging)
            throw PluginInstallError.io(error.localizedDescription)
        }
    }

    func remove(id: String) throws {
        let fm = FileManager.default
        let dest = pluginsDir.appendingPathComponent(id, isDirectory: true)
        if fm.fileExists(atPath: dest.path) {
            try fm.removeItem(at: dest)
        }
    }

    func removeSettings(id: String) {
        let fm = FileManager.default
        let dataFolder = persistentDataDir
            .appendingPathComponent("Plug-ins", isDirectory: true)
            .appendingPathComponent(id, isDirectory: true)
        if fm.fileExists(atPath: dataFolder.path) {
            try? fm.removeItem(at: dataFolder)
        }
    }
}
