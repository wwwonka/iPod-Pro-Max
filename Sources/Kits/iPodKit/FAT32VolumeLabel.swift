import Foundation

/// Minimal, case-preserving FAT32 label edit. The caller must own an unmounted volume or image.
/// Only a root-directory volume entry is changed; neither boot-sector copy nor allocation changes.
public enum FAT32VolumeLabel {
    public enum Failure: LocalizedError {
        case invalidName, invalidVolume(String), noSpace, changed
        public var errorDescription: String? {
            switch self {
            case .invalidName: return "A FAT32 disk name must contain 1–11 ASCII characters, with no control characters or * ? . , ; : / \\ | + = < > [ ] \"."
            case .invalidVolume(let reason): return "Invalid FAT32 volume: \(reason)"
            case .noSpace: return "No free volume-label entry in the FAT32 root directory."
            case .changed: return "The FAT32 directory changed before the rename. No label was written."
            }
        }
    }
    public static func encoded(_ name: String) throws -> Data {
        let bytes = Array(name.utf8)
        let bad = Set("*?.,;:/\\|+=<>[]\"".utf8)
        guard (1...11).contains(bytes.count), name == name.trimmingCharacters(in: .whitespacesAndNewlines),
              bytes.allSatisfy({ $0 >= 0x20 && $0 < 0x7f && !bad.contains($0) }) else { throw Failure.invalidName }
        return Data(bytes + Array(repeating: 0x20, count: 11 - bytes.count))
    }

    public struct Edit: Sendable {
        public let offset: UInt64
        public let original: Data
        public let replacement: Data
        public let previousName: String?
    }

    /// Reads a partition-relative image/device, following the active FAT and fragmented root chain.
    public static func prepare(at url: URL, name: String) throws -> Edit {
        let label = try encoded(name)
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        func read(_ offset: UInt64, _ count: Int) throws -> Data {
            try file.seek(toOffset: offset)
            let data = try file.read(upToCount: count) ?? Data()
            guard data.count == count else { throw Failure.invalidVolume("short read") }
            return data
        }
        let boot = try read(0, 4096)
        func n(_ offset: Int, _ count: Int) -> UInt64 {
            (0..<count).reduce(0) { $0 | (UInt64(boot[offset + $1]) << ($1 * 8)) }
        }
        let bps = n(11, 2), spc = n(13, 1), reserved = n(14, 2), fats = n(16, 1)
        let total = n(32, 4), fatSize = n(36, 4), flags = n(40, 2), root = n(44, 4)
        guard boot[510] == 0x55, boot[511] == 0xaa, [512,1024,2048,4096].contains(bps),
              spc > 0, spc <= 128, spc & (spc - 1) == 0, reserved > 0, (1...2).contains(fats),
              n(17,2) == 0, n(19,2) == 0, n(22,2) == 0, n(42,2) == 0, fatSize > 0,
              total > reserved + fats * fatSize else { throw Failure.invalidVolume("boot sector") }
        let firstData = reserved + fats * fatSize
        let clusters = (total - firstData) / spc
        guard clusters >= 65525, clusters < 0x0ffffff5, (2..<(clusters + 2)).contains(root),
              fatSize * bps / 4 >= clusters + 2 else { throw Failure.invalidVolume("cluster geometry") }
        let active = flags & 0x80 == 0 ? 0 : flags & 0x0f
        guard active < fats else { throw Failure.invalidVolume("active FAT") }
        var cluster = root
        var visited = Set<UInt64>()
        var free: Edit?
        while visited.insert(cluster).inserted {
            guard (2..<(clusters + 2)).contains(cluster), visited.count <= 65536 else { throw Failure.invalidVolume("root directory chain") }
            for sector in 0..<spc {
                let offset = (firstData + (cluster - 2) * spc + sector) * bps
                let data = try read(offset, Int(bps))
                for entry in stride(from: 0, to: data.count, by: 32) {
                    let first = data[entry], attr = data[entry + 11]
                    if first == 0 || first == 0xe5 {
                        if first == 0, free == nil, entry + 32 == data.count { throw Failure.noSpace }
                        if free == nil {
                            var patched = data
                            patched.replaceSubrange(entry..<(entry + 32), with: Data(repeating: 0, count: 32))
                            patched.replaceSubrange(entry..<(entry + 11), with: label)
                            patched[entry + 11] = 0x08
                            // Keep an end marker after a newly occupied end entry, when in this sector.
                            if first == 0, entry + 32 < data.count { patched[entry + 32] = 0 }
                            free = Edit(offset: offset, original: data, replacement: patched, previousName: nil)
                        }
                        if first == 0 { return free! }
                        continue
                    }
                    if attr != 0x0f, attr & 0x08 != 0, attr & 0x10 == 0 {
                        var patched = data
                        patched.replaceSubrange(entry..<(entry + 11), with: label)
                        let old = String(decoding: data[entry..<(entry + 11)], as: UTF8.self).trimmingCharacters(in: .whitespaces)
                        return Edit(offset: offset, original: data, replacement: patched, previousName: old)
                    }
                }
            }
            let fatOffset = (reserved + active * fatSize) * bps + cluster * 4
            // Raw device reads must be sector-aligned.
            let fatSector = try read(fatOffset / bps * bps, Int(bps))
            let pos = Int(fatOffset % bps)
            let next = (0..<4).reduce(UInt64(0)) { $0 | (UInt64(fatSector[pos + $1]) << ($1 * 8)) } & 0x0fffffff
            if next >= 0x0ffffff8 { if let free { return free }; throw Failure.noSpace }
            cluster = next
        }
        throw Failure.invalidVolume("cyclic root directory")
    }

    /// Rechecks the entire sector, writes one aligned sector, flushes and verifies it.
    public static func apply(_ edit: Edit, at url: URL) throws {
        let file = try FileHandle(forUpdating: url)
        defer { try? file.close() }
        try file.seek(toOffset: edit.offset)
        guard try file.read(upToCount: edit.original.count) == edit.original else { throw Failure.changed }
        do {
            try file.seek(toOffset: edit.offset)
            try file.write(contentsOf: edit.replacement)
            try file.synchronize()
            try file.seek(toOffset: edit.offset)
            guard try file.read(upToCount: edit.replacement.count) == edit.replacement else { throw Failure.invalidVolume("label verification") }
        } catch {
            try? file.seek(toOffset: edit.offset)
            try? file.write(contentsOf: edit.original)
            try? file.synchronize()
            throw error
        }
    }
}
