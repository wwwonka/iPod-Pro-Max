import Foundation

/// Reads byte ranges without loading the file. Out-of-range reads return what exists.
final class RandomAccessFile {
    let handle: FileHandle
    let size: Int

    init(url: URL) throws {
        handle = try FileHandle(forReadingFrom: url)
        size = Int((try? handle.seekToEnd()) ?? 0)
    }

    func read(at offset: Int, count: Int) -> [UInt8] {
        guard offset >= 0, offset < size, count > 0 else { return [] }
        do {
            try handle.seek(toOffset: UInt64(offset))
            return [UInt8](try handle.read(upToCount: min(count, size - offset)) ?? Data())
        } catch {
            return []
        }
    }

    func close() { try? handle.close() }
}

enum Bytes {
    static func be32<Buffer: RandomAccessCollection>(_ b: Buffer, _ o: Int) -> Int where Buffer.Index == Int, Buffer.Element == UInt8 {
        guard o + 4 <= b.count else { return 0 }
        return Int(b[o]) << 24 | Int(b[o + 1]) << 16 | Int(b[o + 2]) << 8 | Int(b[o + 3])
    }
    static func be16(_ b: [UInt8], _ o: Int) -> Int {
        guard o + 2 <= b.count else { return 0 }
        return Int(b[o]) << 8 | Int(b[o + 1])
    }
    static func be24<Buffer: RandomAccessCollection>(_ b: Buffer, _ o: Int) -> Int where Buffer.Index == Int, Buffer.Element == UInt8 {
        guard o + 3 <= b.count else { return 0 }
        return Int(b[o]) << 16 | Int(b[o + 1]) << 8 | Int(b[o + 2])
    }
    static func be64(_ b: [UInt8], _ o: Int) -> Int {
        Int(truncatingIfNeeded: unsignedBE64(b, o))
    }
    static func unsignedBE64<Buffer: RandomAccessCollection>(_ b: Buffer, _ o: Int) -> UInt64 where Buffer.Index == Int, Buffer.Element == UInt8 {
        guard o + 8 <= b.count else { return 0 }
        var v: UInt64 = 0
        for i in 0..<8 { v = v << 8 | UInt64(b[o + i]) }
        return v
    }
    static func le32<Buffer: RandomAccessCollection>(_ b: Buffer, _ o: Int) -> Int where Buffer.Index == Int, Buffer.Element == UInt8 {
        guard o + 4 <= b.count else { return 0 }
        return Int(b[o]) | Int(b[o + 1]) << 8 | Int(b[o + 2]) << 16 | Int(b[o + 3]) << 24
    }
    static func le16(_ b: [UInt8], _ o: Int) -> Int {
        guard o + 2 <= b.count else { return 0 }
        return Int(b[o]) | Int(b[o + 1]) << 8
    }
    static func le64(_ b: [UInt8], _ o: Int) -> Int {
        guard o + 8 <= b.count else { return 0 }
        var v: UInt64 = 0
        for i in (0..<8).reversed() { v = v << 8 | UInt64(b[o + i]) }
        return Int(truncatingIfNeeded: v)
    }
    static func synchsafe<Buffer: RandomAccessCollection>(_ b: Buffer, _ o: Int) -> Int where Buffer.Index == Int, Buffer.Element == UInt8 {
        guard o + 4 <= b.count else { return 0 }
        return Int(b[o] & 0x7F) << 21 | Int(b[o + 1] & 0x7F) << 14 | Int(b[o + 2] & 0x7F) << 7 | Int(b[o + 3] & 0x7F)
    }
    /// Four bytes as Latin-1, so MP4's "\u{A9}nam" (0xA9 = ©) compares as written.
    static func fourCC<Buffer: RandomAccessCollection>(_ b: Buffer, _ o: Int) -> String where Buffer.Index == Int, Buffer.Element == UInt8 {
        guard o + 4 <= b.count else { return "" }
        return String(String.UnicodeScalarView(b[o..<(o + 4)].map { UnicodeScalar($0) }))
    }

    static func appendBE32(_ value: UInt32, to data: inout Data) {
        withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) }
    }

    static func appendLE32(_ value: UInt32, to data: inout Data) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }

    static func writeBE<Value: FixedWidthInteger>(_ value: Value, in data: inout Data, at offset: Int) {
        withUnsafeBytes(of: value.bigEndian) { bytes in
            data.replaceSubrange(offset..<(offset + bytes.count), with: bytes)
        }
    }
}
