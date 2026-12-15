import Foundation
import LibraryKit

enum VorbisComments {
    static func parse(_ bytes: [UInt8], into md: inout ExtractedMetadata) {
        _ = visit(bytes, decodeVendor: false, skipEmptyEntries: false) { key, value in
            md.applyVorbis(key: key, value: value)
        }
    }

    static func read(_ bytes: Data) -> (vendor: String?, comments: [(String, String)]) {
        var comments: [(String, String)] = []
        let vendor = visit(bytes, decodeVendor: true, skipEmptyEntries: true) { key, value in
            comments.append((key, value))
        }
        return (vendor, comments)
    }

    /// A vendor string followed by KEY=value entries, all prefixed by little-endian lengths.
    private static func visit<Buffer: RandomAccessCollection>(
        _ bytes: Buffer,
        decodeVendor: Bool,
        skipEmptyEntries: Bool,
        _ consume: (String, String) -> Void
    ) -> String? where Buffer.Index == Int, Buffer.Element == UInt8 {
        guard bytes.count >= 4 else { return nil }
        let vendorEnd = 4 + Bytes.le32(bytes, 0)
        guard vendorEnd <= bytes.count else { return nil }
        let vendor = decodeVendor ? String(decoding: bytes[4..<vendorEnd], as: UTF8.self) : nil
        guard vendorEnd + 4 <= bytes.count else { return vendor }
        let count = Bytes.le32(bytes, vendorEnd)
        var offset = vendorEnd + 4
        for _ in 0..<min(count, 10_000) {
            guard offset + 4 <= bytes.count else { break }
            let length = Bytes.le32(bytes, offset)
            offset += 4
            guard length <= bytes.count - offset, length > 0 || skipEmptyEntries else { break }
            let entry = String(decoding: bytes[offset..<(offset + length)], as: UTF8.self)
            offset += length
            guard let separator = entry.firstIndex(of: "=") else { continue }
            consume(String(entry[..<separator]), String(entry[entry.index(after: separator)...]))
        }
        return vendor
    }

    static func makeBlock(vendor: String, comments: [(String, String)]) -> Data {
        var data = Data()
        let vendorBytes = Data(vendor.utf8)
        Bytes.appendLE32(UInt32(clamping: vendorBytes.count), to: &data)
        data.append(vendorBytes)
        Bytes.appendLE32(UInt32(clamping: comments.count), to: &data)
        for (key, value) in comments {
            let entryBytes = Data("\(key)=\(value)".utf8)
            Bytes.appendLE32(UInt32(clamping: entryBytes.count), to: &data)
            data.append(entryBytes)
        }
        return data
    }
}

extension ExtractedMetadata {
    /// Text fields shared by Vorbis comments (FLAC, Ogg) and the APE-like freeform keys.
    mutating func applyVorbis(key rawKey: String, value: String) {
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        switch rawKey.uppercased() {
        case "TITLE": if title == nil { title = v }
        case "ARTIST": if artist == nil { artist = v }
        case "ALBUM": if album == nil { album = v }
        case "ALBUMARTIST", "ALBUM ARTIST", "ALBUM_ARTIST": if albumArtist == nil { albumArtist = v }
        case "GENRE": if genre == nil { genre = v }
        case "COMPOSER": if composer == nil { composer = v }
        case "COMMENT", "DESCRIPTION": if comment == nil { comment = v }
        case "GROUPING", "CONTENTGROUP": if grouping == nil { grouping = v }
        case "DATE", "YEAR", "ORIGINALDATE":
            if year == 0, let y = Int(v.prefix(4)) { year = y }
            if releaseDate == nil { releaseDate = DateParsing.parseISO(v) }
        case "TRACKNUMBER":
            if trackNumber == 0 { let p = TagText.pair(v); trackNumber = p.0; if p.1 > 0 { trackCount = p.1 } }
        case "TRACKTOTAL", "TOTALTRACKS": if trackCount == 0 { trackCount = Int(v) ?? 0 }
        case "DISCNUMBER":
            if discNumber == 0 { let p = TagText.pair(v); discNumber = p.0; if p.1 > 0 { discCount = p.1 } }
        case "DISCTOTAL", "TOTALDISCS": if discCount == 0 { discCount = Int(v) ?? 0 }
        case "BPM": if bpm == 0 { bpm = Int(Double(v) ?? 0) }
        case "COMPILATION": compilation = (Int(v) ?? 0) != 0
        case MusicSection.tagKey:
            if section == nil { section = MusicSection(tagValue: v) }
        case "LYRICS", "UNSYNCEDLYRICS", "UNSYNCEDLYRIC": if !v.isEmpty { hasLyrics = true }
        case "METADATA_BLOCK_PICTURE":
            if let raw = Data(base64Encoded: v, options: .ignoreUnknownCharacters),
               let img = FLACReader.pictureData(fromBlock: [UInt8](raw)) {
                if artworkData == nil { artworkData = img }
                else if collectAdditionalArtworks { additionalArtworks.append(img) }
            }
        case "COVERART":
            if let raw = Data(base64Encoded: v, options: .ignoreUnknownCharacters), !raw.isEmpty {
                if artworkData == nil { artworkData = raw }
                else if collectAdditionalArtworks { additionalArtworks.append(raw) }
            }
        default: break
        }
    }
}
