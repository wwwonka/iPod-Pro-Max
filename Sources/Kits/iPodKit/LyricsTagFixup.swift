//
//  LyricsTagFixup.swift
//  iPod Pro Max
//
//  The classic click-wheel Lyrics screen only reads the ID3v2.3 USLT frame with plain text —
//  it silently ignores ID3v2.4 USLT and synchronized SYLT / LRC timestamps. This helper converts
//  LRC timestamps to plain text, strips instrumental placeholders or blank frames, and rewrites
//  ID3v2.4 headers to ID3v2.3 (keeping audio data untouched).
//

import Foundation

/// What counts as lyrics, plus shared LRC -> plain text and instrumental normalization.
public enum LyricsText: Sendable {
    public static func isReal(_ text: String?) -> Bool {
        guard let text else { return false }
        let cleaned = text.replacingOccurrences(of: "\0", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        return !cleaned.isEmpty && !isInstrumentalNotice(cleaned)
    }

    public static func isInstrumentalNotice(_ text: String) -> Bool {
        let stripped = text
            .replacingOccurrences(of: "\0", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "[]()♪♫*-_.~ "))
            .lowercased()
        return stripped == "instrumental" || stripped == "instrumental version"
    }

    /// Strips LRC metadata headers (`[ti:...]`, `[ar:...]`, ...), `[mm:ss.xx]` timestamps, and
    /// inline karaoke `<mm:ss.xx>` markers, returning clean plain text with at most single blank
    /// line separators between stanzas.
    public static func strippedPlainText(_ raw: String) -> String {
        let normalized = raw
            .replacingOccurrences(of: "\0", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        var lines: [String] = []
        var previousWasBlank = true
        for rawLine in normalized.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if isLRCMetadataHeader(trimmed) { continue }
            var line = stripLeadingLRCTimestamps(trimmed)
            line = stripInlineKaraokeTimestamps(line)
            line = line.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                if !previousWasBlank {
                    lines.append("")
                    previousWasBlank = true
                }
            } else {
                lines.append(line)
                previousWasBlank = false
            }
        }
        while lines.last == "" { lines.removeLast() }
        return lines.joined(separator: "\n")
    }

    private static func isLRCMetadataHeader(_ line: String) -> Bool {
        guard line.hasPrefix("["), line.hasSuffix("]"), let colon = line.firstIndex(of: ":") else { return false }
        let key = line[line.index(after: line.startIndex)..<colon].lowercased()
        return ["ti", "ar", "al", "au", "by", "offset", "length", "re", "ve", "tool"].contains(key)
    }

    private static func stripLeadingLRCTimestamps(_ s: String) -> String {
        var current = s[...]
        while current.hasPrefix("["), let close = current.firstIndex(of: "]") {
            let inside = String(current[current.index(after: current.startIndex)..<close])
            guard looksLikeTimestamp(inside) else { break }
            current = current[current.index(after: close)...].drop(while: { $0 == " " || $0 == "\t" })
        }
        return String(current)
    }

    private static func stripInlineKaraokeTimestamps(_ s: String) -> String {
        var result = ""
        result.reserveCapacity(s.count)
        var i = s.startIndex
        while i < s.endIndex {
            if s[i] == "<", let close = s[i...].firstIndex(of: ">") {
                let inside = String(s[s.index(after: i)..<close])
                if looksLikeTimestamp(inside) {
                    i = s.index(after: close)
                    continue
                }
            }
            result.append(s[i])
            i = s.index(after: i)
        }
        return result
    }

    private static func looksLikeTimestamp(_ token: String) -> Bool {
        let parts = token.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2,
              !parts[0].isEmpty, parts[0].allSatisfy(\.isNumber) else { return false }
        let secParts = parts[1].split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        guard !secParts[0].isEmpty, secParts[0].allSatisfy(\.isNumber) else { return false }
        if secParts.count == 2, !secParts[1].isEmpty, !secParts[1].allSatisfy(\.isNumber) { return false }
        return true
    }

    /// Decodes a USLT payload (`encoding byte` + 3-byte lang + null-terminated descriptor + text).
    public static func decodedUSLTText(payload: Data) -> String? {
        guard payload.count > 4 else { return nil }
        let enc = payload[payload.startIndex]
        let isUTF16 = (enc == 1 || enc == 2)
        var i = payload.index(payload.startIndex, offsetBy: 4)
        if isUTF16 {
            while i + 1 < payload.endIndex {
                if payload[i] == 0 && payload[i + 1] == 0 {
                    i += 2
                    break
                }
                i += 2
            }
        } else {
            while i < payload.endIndex {
                if payload[i] == 0 {
                    i += 1
                    break
                }
                i += 1
            }
        }
        guard i < payload.endIndex else { return nil }
        let body = payload[i..<payload.endIndex]
        switch enc {
        case 0: return String(data: body, encoding: .isoLatin1)
        case 1: return String(data: body, encoding: .utf16)
        case 2: return String(data: body, encoding: .utf16BigEndian)
        default: return String(data: body, encoding: .utf8)
        }
    }

    /// Encodes a clean UTF-16 ID3v2.3 / UTF-8 USLT payload (UTF-16LE with BOM guarantees ID3v2.3 compatibility).
    public static func encodedUSLTv23Payload(plainText: String) -> Data {
        var payload = Data([0x01]) // UTF-16 with BOM
        payload.append(contentsOf: "eng".utf8)
        payload.append(contentsOf: [0x00, 0x00]) // empty UTF-16 descriptor
        if let encoded = plainText.data(using: .utf16LittleEndian) {
            payload.append(contentsOf: [0xFF, 0xFE])
            payload.append(encoded)
        }
        return payload
    }
}

public enum LyricsTagFixup: Sendable {
    static func isBlankLyricsFrame(_ payload: Data) -> Bool {
        if let text = LyricsText.decodedUSLTText(payload: payload) {
            return !LyricsText.isReal(text)
        }
        return payload.dropFirst(4).allSatisfy { [0x00, 0x09, 0x0A, 0x0D, 0x20, 0xFE, 0xFF].contains($0) }
    }

    public static func withoutLyrics(for url: URL, destination: URL) throws -> URL? {
        guard url.pathExtension.lowercased() == "mp3", let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 10), head.count == 10,
              head[0] == 0x49, head[1] == 0x44, head[2] == 0x33, head[3] == 3 || head[3] == 4,
              head[5] & 0xD0 == 0 else { return nil }
        let major = head[3]
        let tagSize = synchsafeInt(head, 6)
        guard let tag = try? handle.read(upToCount: tagSize), tag.count == tagSize else { return nil }
        var kept = Data(), found = false, offset = 0
        while offset + 10 <= tag.count {
            let start = tag.startIndex + offset
            guard tag[start] != 0 else { break }
            let size = major == 4 ? synchsafeInt(tag, start + 4)
                : (Int(tag[start + 4]) << 24 | Int(tag[start + 5]) << 16 | Int(tag[start + 6]) << 8 | Int(tag[start + 7]))
            guard size >= 0, offset + 10 + size <= tag.count else { return nil }
            let id = String(decoding: tag[start..<start + 4], as: UTF8.self)
            if id == "USLT" && isBlankLyricsFrame(tag[start + 10..<start + 10 + size]) { found = true }
            else { kept.append(tag[start..<start + 10 + size]) }
            offset += 10 + size
        }
        guard found else { return nil }
        var header = Data(head.prefix(6))
        header.append(contentsOf: synchsafeBytes(kept.count))
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: destination.path, contents: header + kept)
        let out = try FileHandle(forWritingTo: destination)
        defer { try? out.close() }
        try out.seekToEnd()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { try out.write(contentsOf: chunk) }
        return destination
    }

    /// Returns the ID3v2 major version (3, 4, …) from the file's header, or nil if it has no ID3v2 tag.
    public static func id3Version(of url: URL) -> Int? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 10), header.count == 10,
              header[0] == 0x49, header[1] == 0x44, header[2] == 0x33 else { return nil }
        return Int(header[3])
    }

    /// Rewrites an MP3 to ID3v2.3 with plain-text `USLT` lyrics (stripping any LRC timestamps and
    /// removing blank/instrumental lyrics frames) whenever needed (ID3v2.4+ or timestamped/dirty
    /// `USLT`). Returns `destination` if rewritten, `nil` when already clean ID3v2.3 or no USLT.
    public static func ensureID3v23(for url: URL, destination: URL, replacementPlainLyrics: String? = nil) throws -> URL? {
        guard url.pathExtension.lowercased() == "mp3",
              let data = try? Data(contentsOf: url), data.count > 10,
              data[0] == 0x49, data[1] == 0x44, data[2] == 0x33 else { return nil }

        let major = data[3]
        guard major == 3 || major >= 4 else { return nil }
        let headerFlags = data[5]
        guard headerFlags & 0x80 == 0 else { return nil }
        let tagSize = synchsafeInt(data, 6)
        var offset = 10
        if headerFlags & 0x40 != 0 {
            guard offset + 4 <= data.count else { return nil }
            offset += major >= 4 ? synchsafeInt(data, offset) : (Int(data[offset]) << 24 | Int(data[offset + 1]) << 16 | Int(data[offset + 2]) << 8 | Int(data[offset + 3]))
        }
        let tagEnd = 10 + tagSize
        guard tagEnd <= data.count else { return nil }

        var frames: [(id: String, payload: Data)] = []
        var sawUSLT = false
        var usltChanged = false
        while offset + 10 <= tagEnd {
            guard data[offset] != 0 else { break }
            guard let id = String(data: data[offset..<offset + 4], encoding: .ascii),
                  id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { break }
            let frameSize = major >= 4 ? synchsafeInt(data, offset + 4)
                : (Int(data[offset + 4]) << 24 | Int(data[offset + 5]) << 16 | Int(data[offset + 6]) << 8 | Int(data[offset + 7]))
            let payloadStart = offset + 10
            let payloadEnd = payloadStart + frameSize
            guard frameSize > 0, payloadEnd <= tagEnd else { break }
            let payload = Data(data[payloadStart..<payloadEnd])
            if id == "USLT" {
                sawUSLT = true
                if replacementPlainLyrics == nil {
                    if let decoded = LyricsText.decodedUSLTText(payload: payload) {
                        let stripped = LyricsText.strippedPlainText(decoded)
                        if !LyricsText.isReal(stripped) {
                            usltChanged = true
                        } else if stripped != decoded {
                            frames.append((id, LyricsText.encodedUSLTv23Payload(plainText: stripped)))
                            usltChanged = true
                        } else if data[offset + 9] & 0x0F == 0 {
                            frames.append((id, payload))
                        }
                    } else if data[offset + 9] & 0x0F == 0 {
                        frames.append((id, payload))
                    }
                } else {
                    usltChanged = true
                }
            } else if data[offset + 9] & 0x0F == 0 {
                frames.append((id, payload))
            }
            offset = payloadEnd
        }

        if let replacement = replacementPlainLyrics {
            let clean = LyricsText.strippedPlainText(replacement)
            if LyricsText.isReal(clean) {
                frames.append(("USLT", LyricsText.encodedUSLTv23Payload(plainText: clean)))
                usltChanged = true
            }
        }

        let needsVersionUpgrade = major >= 4 && sawUSLT
        guard needsVersionUpgrade || usltChanged else { return nil }

        var body = Data()
        for f in frames {
            body.append(f.id.data(using: .ascii)!)
            body.append(contentsOf: bigEndian32(f.payload.count))
            body.append(contentsOf: [0, 0])
            body.append(f.payload)
        }
        var header = Data([0x49, 0x44, 0x33, 3, 0, 0])
        header.append(contentsOf: synchsafeBytes(body.count))

        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (header + body + data[tagEnd...]).write(to: destination, options: .atomic)
        return destination
    }

    private static func synchsafeInt(_ data: Data, _ offset: Int) -> Int {
        let b = data[offset..<offset + 4]
        let a = Array(b)
        return (Int(a[0] & 0x7F) << 21) | (Int(a[1] & 0x7F) << 14) | (Int(a[2] & 0x7F) << 7) | Int(a[3] & 0x7F)
    }

    private static func synchsafeBytes(_ n: Int) -> [UInt8] {
        [UInt8((n >> 21) & 0x7F), UInt8((n >> 14) & 0x7F), UInt8((n >> 7) & 0x7F), UInt8(n & 0x7F)]
    }

    private static func bigEndian32(_ n: Int) -> [UInt8] {
        [UInt8((n >> 24) & 0xFF), UInt8((n >> 16) & 0xFF), UInt8((n >> 8) & 0xFF), UInt8(n & 0xFF)]
    }
}
