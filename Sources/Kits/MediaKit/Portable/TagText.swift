import Foundation

enum TagText {
    /// "3/12" → (3, 12).
    static func pair(_ s: String) -> (Int, Int) {
        let parts = s.split(separator: "/", maxSplits: 1)
        let n = Int(parts.first?.trimmingCharacters(in: .whitespaces) ?? "") ?? 0
        let total = parts.count > 1 ? Int(parts[1].trimmingCharacters(in: .whitespaces)) ?? 0 : 0
        return (n, total)
    }

    static func latin1(_ b: ArraySlice<UInt8>) -> String {
        String(String.UnicodeScalarView(b.map { Unicode.Scalar($0) }))
    }

    /// Decodes an ID3 text payload in `encoding` (0 Latin-1, 1 UTF-16 with BOM, 2 UTF-16BE, 3 UTF-8).
    static func decode(_ b: ArraySlice<UInt8>, encoding: UInt8) -> String {
        switch encoding {
        case 1, 2:
            var bytes = Array(b)
            var bigEndian = encoding == 2
            if bytes.count >= 2 {
                if bytes[0] == 0xFF && bytes[1] == 0xFE { bigEndian = false; bytes.removeFirst(2) }
                else if bytes[0] == 0xFE && bytes[1] == 0xFF { bigEndian = true; bytes.removeFirst(2) }
            }
            var units: [UInt16] = []
            units.reserveCapacity(bytes.count / 2)
            var i = 0
            while i + 1 < bytes.count {
                let u = bigEndian ? UInt16(bytes[i]) << 8 | UInt16(bytes[i + 1]) : UInt16(bytes[i + 1]) << 8 | UInt16(bytes[i])
                units.append(u)
                i += 2
            }
            return String(decoding: units, as: UTF16.self)
        case 3:
            return String(decoding: b, as: UTF8.self)
        default:
            return latin1(b)
        }
    }

    /// Index just past the string terminator starting at `start` (1 zero byte, or 2 for UTF-16).
    static func terminatorEnd(_ b: [UInt8], from start: Int, encoding: UInt8) -> (stringEnd: Int, next: Int) {
        if encoding == 1 || encoding == 2 {
            var i = start
            while i + 1 < b.count {
                if b[i] == 0 && b[i + 1] == 0 { return (i, i + 2) }
                i += 2
            }
            return (b.count, b.count)
        }
        var i = start
        while i < b.count {
            if b[i] == 0 { return (i, i + 1) }
            i += 1
        }
        return (b.count, b.count)
    }

    /// First value of a (possibly NUL-separated, ID3v2.4) text frame.
    static func firstValue(_ s: String) -> String {
        s.split(separator: "\0", omittingEmptySubsequences: true).first.map(String.init) ?? ""
    }

    static func fraction(_ number: Int, total: Int) -> String {
        guard number > 0 else { return "" }
        return total > 0 ? "\(number)/\(total)" : "\(number)"
    }
}
