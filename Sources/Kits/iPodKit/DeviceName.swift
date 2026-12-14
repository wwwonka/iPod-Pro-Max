import Foundation
import LibraryKit

/// Database naming is independent of the operating system's volume-label API.
public enum DeviceName {
    public struct RenameFailure: LocalizedError {
        public var message: String
        public var volumeNameMayHaveChanged: Bool
        public init(_ message: String, volumeNameMayHaveChanged: Bool = false) {
            self.message = message; self.volumeNameMayHaveChanged = volumeNameMayHaveChanged
        }
        public var errorDescription: String? { message }
    }
    public static func validate(_ raw: String) throws -> String {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.utf8.count <= 255,
              !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw IPodDBError.io("The iPod name must contain 1–255 bytes and no control characters.")
        }
        return name
    }
    /// Builds and verifies the replacement before any write. Uses the master playlist (iTunes name).
    public static func database(for device: IPodDevice, named raw: String) throws -> Data {
        let name = try validate(raw)
        guard device.supportLevel != .unsupported else { throw IPodDBError.io("This iPod’s database signature is not supported for renaming.") }
        var db = try device.readDatabase()
        db.name = name
        let data = try ITunesDBWriter(database: db, checksum: device.checksumType, firewireID: device.firewireIDBytes,
                                  artistAlbumsByYear: DeviceTagRules.stored(atMountPoint: device.mountPoint).artistAlbumsByYear).write().data
        guard try ITunesDBReader(data: data).parse().name == name else { throw IPodDBError.io("The iTunes name could not be verified.") }
        return data
    }

    /// Persist the iTunes name before the temporary unmount. Cancelled/failed volume renames
    /// restore the exact original database, unless the volume label may already have changed.
    public static func rename(_ device: IPodDevice, to raw: String,
                              renameVolume: (IPodDevice, String) throws -> URL) throws -> URL {
        let name = try validate(raw)
        let replacement = try database(for: device, named: name)
        let exists = FileManager.default.fileExists(atPath: device.iTunesDBURL.path)
        let original = exists ? try Data(contentsOf: device.iTunesDBURL) : nil
        try FileOps.writeReplacing(replacement, to: device.iTunesDBURL)
        if device.isSimulated { return device.mountPoint }
        do { return try renameVolume(device, name) }
        catch {
            if (error as? RenameFailure)?.volumeNameMayHaveChanged == true { throw error }
            guard FileManager.default.fileExists(atPath: device.controlDir.path) else {
                throw RenameFailure("\(error.localizedDescription) The iTunes name was written, but the disk is unavailable for rollback. Reconnect the iPod.", volumeNameMayHaveChanged: true)
            }
            do {
                if let original { try FileOps.writeReplacing(original, to: device.iTunesDBURL) }
                else { try FileManager.default.removeItem(at: device.iTunesDBURL) }
            } catch let rollback {
                throw RenameFailure("\(error.localizedDescription) Restoring the previous iTunes name also failed: \(rollback.localizedDescription)", volumeNameMayHaveChanged: true)
            }
            throw error
        }
    }
}
