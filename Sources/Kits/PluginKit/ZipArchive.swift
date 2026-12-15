import Foundation

/// Pure-Swift, Foundation-only ZIP archive reader and writer (Store + RFC 1951 DEFLATE inflate/deflate).
/// No external libraries (`Compression`, `zlib`, `unzip` binary) so `.ippmplugin` packages work
/// identically on macOS, Linux (including static musl), and Windows.
public enum ZipArchiveError: LocalizedError, Equatable {
    case invalidArchive(String)
    case unsafePath(String)
    case unsupportedCompression(UInt16)
    case corruptedData(String)

    public var errorDescription: String? {
        switch self {
        case .invalidArchive(let msg): "Invalid ZIP archive: \(msg)"
        case .unsafePath(let path): "Unsafe archive path: \(path)"
        case .unsupportedCompression(let method): "Unsupported ZIP compression method: \(method)"
        case .corruptedData(let msg): "Corrupted ZIP data: \(msg)"
        }
    }
}

public struct ZipEntry: Sendable, Equatable {
    public var path: String
    public var data: Data
    public var unixPermissions: UInt16

    public init(path: String, data: Data, unixPermissions: UInt16 = 0o644) {
        self.path = path
        self.data = data
        self.unixPermissions = unixPermissions
    }
}

public enum ZipArchive {
    // MARK: - Reading

    public static func read(from url: URL) throws -> [ZipEntry] {
        let data = try Data(contentsOf: url)
        return try read(data: data)
    }

    /// Reads only the named entries, mapping the file instead of loading it: a 60 MB game
    /// archive costs the pages of its central directory and of those entries.
    public static func read(from url: URL, only names: Set<String>) throws -> [ZipEntry] {
        try read(from: url) { names.contains($0) }
    }

    /// Same, for the entries whose raw name passes `include`.
    public static func read(from url: URL, where include: (String) -> Bool) throws -> [ZipEntry] {
        let data = try Data(contentsOf: url, options: .alwaysMapped)
        return try withoutActuallyEscaping(include) { try read(data: data, where: $0) }
    }

    public static func read(data: Data, where include: ((String) -> Bool)? = nil) throws -> [ZipEntry] {
        guard data.count >= 22 else {
            throw ZipArchiveError.invalidArchive("file too small")
        }
        // Locate End of Central Directory (0x06054b50) scanning backwards from end (max comment 65535 bytes).
        let minOffset = max(0, data.count - 22 - 65535)
        var eocdOffset: Int?
        var pos = data.count - 22
        while pos >= minOffset {
            if readUInt32LE(data, pos) == 0x06054B50 {
                let commentLen = Int(readUInt16LE(data, pos + 20))
                if pos + 22 + commentLen == data.count {
                    eocdOffset = pos
                    break
                }
            }
            pos -= 1
        }
        guard let eocd = eocdOffset else {
            throw ZipArchiveError.invalidArchive("missing end-of-central-directory record")
        }

        let entryCount = Int(readUInt16LE(data, eocd + 10))
        let cdSize = Int(readUInt32LE(data, eocd + 12))
        let cdOffset = Int(readUInt32LE(data, eocd + 16))
        guard cdOffset >= 0, cdSize >= 0, cdOffset + cdSize <= eocd else {
            throw ZipArchiveError.invalidArchive("central directory out of bounds")
        }

        var entries: [ZipEntry] = []
        entries.reserveCapacity(entryCount)
        var cursor = cdOffset
        for _ in 0..<entryCount {
            guard cursor + 46 <= cdOffset + cdSize,
                  readUInt32LE(data, cursor) == 0x02014B50 else {
                throw ZipArchiveError.invalidArchive("invalid central directory header")
            }
            let versionMadeBy = readUInt16LE(data, cursor + 4)
            let method = readUInt16LE(data, cursor + 10)
            let expectedCRC = readUInt32LE(data, cursor + 16)
            let compressedSize = Int(readUInt32LE(data, cursor + 20))
            let uncompressedSize = Int(readUInt32LE(data, cursor + 24))
            let nameLen = Int(readUInt16LE(data, cursor + 28))
            let extraLen = Int(readUInt16LE(data, cursor + 30))
            let commentLen = Int(readUInt16LE(data, cursor + 32))
            let externalAttrs = readUInt32LE(data, cursor + 38)
            let localHeaderOffset = Int(readUInt32LE(data, cursor + 42))

            let nameStart = cursor + 46
            guard nameStart + nameLen + extraLen + commentLen <= cdOffset + cdSize else {
                throw ZipArchiveError.invalidArchive("central directory entry truncated")
            }
            let nameData = data[nameStart..<(nameStart + nameLen)]
            guard let rawName = String(data: nameData, encoding: .utf8) else {
                throw ZipArchiveError.invalidArchive("non-UTF-8 entry name")
            }
            cursor = nameStart + nameLen + extraLen + commentLen

            // Skip directory entries (ending with '/')
            if rawName.hasSuffix("/") { continue }
            if let include, !include(rawName) { continue }

            let cleanPath = try sanitizeRelativePath(rawName)

            // Read local file header to find payload start
            guard localHeaderOffset >= 0, localHeaderOffset + 30 <= cdOffset,
                  readUInt32LE(data, localHeaderOffset) == 0x04034B50 else {
                throw ZipArchiveError.invalidArchive("invalid local file header for \(cleanPath)")
            }
            let localNameLen = Int(readUInt16LE(data, localHeaderOffset + 26))
            let localExtraLen = Int(readUInt16LE(data, localHeaderOffset + 28))
            let payloadStart = localHeaderOffset + 30 + localNameLen + localExtraLen
            guard payloadStart + compressedSize <= cdOffset else {
                throw ZipArchiveError.invalidArchive("compressed payload out of bounds for \(cleanPath)")
            }
            let compressedData = data[payloadStart..<(payloadStart + compressedSize)]

            // Reject symlinks (S_IFLNK = 0o120000) for security
            let creatorOS = versionMadeBy >> 8
            let unixMode = UInt16((externalAttrs >> 16) & 0xFFFF)
            if creatorOS == 3 && (unixMode & 0o170000) == 0o120000 {
                throw ZipArchiveError.unsafePath(cleanPath)
            }

            let uncompressed: Data
            switch method {
            case 0:
                uncompressed = Data(compressedData)
            case 8:
                uncompressed = try Deflate.inflate(Data(compressedData), expectedSize: uncompressedSize)
            default:
                throw ZipArchiveError.unsupportedCompression(method)
            }

            guard uncompressed.count == uncompressedSize else {
                throw ZipArchiveError.corruptedData("size mismatch for \(cleanPath)")
            }
            guard CRC32.checksum(uncompressed) == expectedCRC else {
                throw ZipArchiveError.corruptedData("CRC-32 mismatch for \(cleanPath)")
            }

            let perms: UInt16 = (creatorOS == 3 && (unixMode & 0o777) != 0) ? (unixMode & 0o777) : 0o644
            entries.append(ZipEntry(path: cleanPath, data: uncompressed, unixPermissions: perms))
        }

        return entries
    }

    // MARK: - Writing

    public static func write(entries: [ZipEntry], to url: URL) throws {
        let archiveData = try writeData(entries: entries)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try archiveData.write(to: url, options: .atomic)
    }

    public static func writeData(entries: [ZipEntry]) throws -> Data {
        var output = Data()
        struct CentralRecord {
            var nameData: Data
            var crc: UInt32
            var method: UInt16
            var compressedSize: UInt32
            var uncompressedSize: UInt32
            var localHeaderOffset: UInt32
            var unixPermissions: UInt16
        }
        var records: [CentralRecord] = []
        records.reserveCapacity(entries.count)

        for entry in entries {
            let clean = try sanitizeRelativePath(entry.path)
            let nameData = Data(clean.utf8)
            let crc = CRC32.checksum(entry.data)
            let deflated = Deflate.deflateFixed(entry.data)
            let useDeflate = deflated.count < entry.data.count
            let method: UInt16 = useDeflate ? 8 : 0
            let payload = useDeflate ? deflated : entry.data

            let localOffset = UInt32(output.count)
            // Local file header (30 bytes)
            appendUInt32LE(&output, 0x04034B50)
            appendUInt16LE(&output, 20) // version needed: 2.0
            appendUInt16LE(&output, 0x0800) // UTF-8 filename flag
            appendUInt16LE(&output, method)
            appendUInt16LE(&output, 0) // mod time
            appendUInt16LE(&output, 0x5421) // mod date
            appendUInt32LE(&output, crc)
            appendUInt32LE(&output, UInt32(payload.count))
            appendUInt32LE(&output, UInt32(entry.data.count))
            appendUInt16LE(&output, UInt16(nameData.count))
            appendUInt16LE(&output, 0) // extra len
            output.append(nameData)
            output.append(payload)

            records.append(CentralRecord(
                nameData: nameData,
                crc: crc,
                method: method,
                compressedSize: UInt32(payload.count),
                uncompressedSize: UInt32(entry.data.count),
                localHeaderOffset: localOffset,
                unixPermissions: entry.unixPermissions
            ))
        }

        let cdOffset = UInt32(output.count)
        for rec in records {
            appendUInt32LE(&output, 0x02014B50)
            appendUInt16LE(&output, (3 << 8) | 20) // Unix creator (3), spec 2.0
            appendUInt16LE(&output, 20)
            appendUInt16LE(&output, 0x0800) // UTF-8
            appendUInt16LE(&output, rec.method)
            appendUInt16LE(&output, 0)
            appendUInt16LE(&output, 0x5421)
            appendUInt32LE(&output, rec.crc)
            appendUInt32LE(&output, rec.compressedSize)
            appendUInt32LE(&output, rec.uncompressedSize)
            appendUInt16LE(&output, UInt16(rec.nameData.count))
            appendUInt16LE(&output, 0) // extra
            appendUInt16LE(&output, 0) // comment
            appendUInt16LE(&output, 0) // disk number
            appendUInt16LE(&output, 0) // internal attrs
            let extAttrs = (UInt32(0o100000 | (rec.unixPermissions & 0o777)) << 16)
            appendUInt32LE(&output, extAttrs)
            appendUInt32LE(&output, rec.localHeaderOffset)
            output.append(rec.nameData)
        }
        let cdSize = UInt32(output.count) - cdOffset

        // End of Central Directory (22 bytes)
        appendUInt32LE(&output, 0x06054B50)
        appendUInt16LE(&output, 0) // disk
        appendUInt16LE(&output, 0) // cd disk
        appendUInt16LE(&output, UInt16(records.count))
        appendUInt16LE(&output, UInt16(records.count))
        appendUInt32LE(&output, cdSize)
        appendUInt32LE(&output, cdOffset)
        appendUInt16LE(&output, 0) // comment len

        return output
    }

    // MARK: - Path Safety

    public static func sanitizeRelativePath(_ raw: String) throws -> String {
        let normalized = raw.replacingOccurrences(of: "\\", with: "/")
        guard !normalized.isEmpty, !normalized.hasPrefix("/"), !normalized.contains("\0") else {
            throw ZipArchiveError.unsafePath(raw)
        }
        let parts = normalized.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        for part in parts {
            if part.isEmpty || part == "." || part == ".." {
                throw ZipArchiveError.unsafePath(raw)
            }
        }
        return parts.joined(separator: "/")
    }

    private static func readUInt16LE(_ data: Data, _ offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func readUInt32LE(_ data: Data, _ offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    private static func appendUInt16LE(_ data: inout Data, _ value: UInt16) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
    }

    private static func appendUInt32LE(_ data: inout Data, _ value: UInt32) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 24) & 0xFF))
    }
}

// MARK: - CRC32

public enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 {
            c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
        }
        return c
    }

    public static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }
}
