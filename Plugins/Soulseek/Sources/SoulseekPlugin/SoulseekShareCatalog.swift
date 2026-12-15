import Foundation
import PluginKit

/// Indexes wire paths and keeps the ordered directory listing published to peers.
struct SoulseekShareCatalog {
    private var byVirtualPath: [String: SlskSharedFile] = [:]
    private var directories: [(directory: String, files: [(filename: String, size: UInt64, bitrate: UInt32?, duration: UInt32?)])] = []

    var isEmpty: Bool { directories.isEmpty }

    mutating func replace(with entries: [ShareIndexEntry]) {
        var byPath: [String: SlskSharedFile] = [:]
        var dirs: [String: [(filename: String, size: UInt64, bitrate: UInt32?, duration: UInt32?)]] = [:]

        for entry in entries {
            let slskPath = entry.virtualPath.replacingOccurrences(of: "/", with: "\\")
            let parts = slskPath.split(separator: "\\", omittingEmptySubsequences: true)
            let dirName = parts.count > 1 ? parts.dropLast().joined(separator: "\\") : "Music"
            let fileNameOnly = parts.last.map(String.init) ?? slskPath
            let fullVirtual = "\(dirName)\\\(fileNameOnly)"

            let item = SlskSharedFile(
                virtualDirectory: dirName,
                filename: fileNameOnly,
                fullVirtualPath: fullVirtual,
                realPath: entry.realPath,
                size: UInt64(max(0, entry.size)),
                bitrate: entry.bitrateKbps.map { UInt32(max(0, $0)) },
                duration: entry.durationMs.map { UInt32(max(0, $0 / 1000)) }
            )
            byPath[fullVirtual] = item
            byPath[slskPath] = item
            dirs[dirName, default: []].append((
                filename: fileNameOnly,
                size: item.size,
                bitrate: item.bitrate,
                duration: item.duration
            ))
        }

        self.byVirtualPath = byPath
        self.directories = dirs.keys.sorted().map { dir in
            (directory: dir, files: dirs[dir] ?? [])
        }
    }

    func file(named name: String, normalizingSeparators: Bool = false) -> SlskSharedFile? {
        if let file = byVirtualPath[name] { return file }
        guard normalizingSeparators else { return nil }
        return byVirtualPath[name.replacingOccurrences(of: "/", with: "\\")]
    }

    func sharesReply() -> Data {
        MessageBuilder.sharesReplyMessage(files: directories)
    }

    func counts() -> (dirs: Int, files: Int) {
        let dirCount = directories.count
        let fileCount = directories.reduce(0) { $0 + $1.files.count }
        return (dirCount, fileCount)
    }

    mutating func remove(_ file: SlskSharedFile, requestedName: String) {
        byVirtualPath.removeValue(forKey: file.fullVirtualPath)
        byVirtualPath.removeValue(forKey: requestedName)
        directories = directories.compactMap { dir in
            guard dir.directory == file.virtualDirectory else { return dir }
            let remaining = dir.files.filter { $0.filename != file.filename }
            return remaining.isEmpty ? nil : (directory: dir.directory, files: remaining)
        }
    }

}
