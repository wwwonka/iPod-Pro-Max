import Foundation
import iPodKit
import LibraryKit

enum AIFFReader {
    static func read(_ file: RandomAccessFile, into md: inout ExtractedMetadata) {
        md.isLossless = true
        var o = 12
        while o + 8 <= file.size {
            let h = file.read(at: o, count: 8)
            let id = Bytes.fourCC(h, 0)
            let size = Bytes.be32(h, 4)
            let start = o + 8
            switch id {
            case "COMM":
                let b = file.read(at: start, count: min(size, 32))
                guard b.count >= 18 else { break }
                let channels = Bytes.be16(b, 0)
                let frames = Bytes.be32(b, 2)
                let bits = Bytes.be16(b, 6)
                let rate = extended80(Array(b[8..<18]))
                if rate > 0 {
                    md.sampleRate = Int(rate)
                    md.durationMs = Int((Double(frames) / rate * 1000).rounded())
                    md.bitrate = Int(rate) * channels * bits / 1000
                }
            case "ID3 ", "id3 ":
                ID3Reader.readV2(file, at: start, into: &md)
            default: break
            }
            o = start + size + (size & 1)
        }
    }

    /// The 80-bit IEEE extended float AIFF uses for its sample rate.
    static func extended80(_ b: [UInt8]) -> Double {
        guard b.count >= 10 else { return 0 }
        let exponent = Int(b[0] & 0x7F) << 8 | Int(b[1])
        var mantissa: UInt64 = 0
        for i in 2..<10 { mantissa = mantissa << 8 | UInt64(b[i]) }
        if exponent == 0 && mantissa == 0 { return 0 }
        let value = Double(mantissa) * pow(2.0, Double(exponent - 16383 - 63))
        return b[0] & 0x80 != 0 ? -value : value
    }
}

enum AIFFWriter {
    /// Replaces the file's ID3 chunk (or adds one) and keeps every other chunk byte for byte.
    static func write(
        url: URL,
        track: LibraryTrack,
        customArtworkData: Data?,
        additionalArtworkData: [Data]?,
        isrc: String?
    ) throws {
        let original = try Data(contentsOf: url)
        guard original.count >= 12, original.prefix(4) == Data("FORM".utf8),
              [Data("AIFF".utf8), Data("AIFC".utf8)].contains(original.subdata(in: 8..<12)) else {
            throw IPodDBError.io("Not an AIFF file: \(url.lastPathComponent)")
        }
        var chunks = Data()
        var existingID3 = Data()
        var offset = 12
        while offset + 8 <= original.count {
            let id = original.subdata(in: offset..<offset + 4)
            let size = Bytes.be32(original, offset + 4)
            let end = min(original.count, offset + 8 + size)
            let padded = min(original.count, end + (size % 2))
            if id == Data("ID3 ".utf8) || id == Data("id3 ".utf8) {
                existingID3 = original.subdata(in: offset + 8..<end)
            } else {
                chunks.append(original.subdata(in: offset..<padded))
                // Chunks start on even offsets: restore a pad byte missing at the end of the file.
                if (padded - offset) % 2 == 1 { chunks.append(0) }
            }
            offset = padded
        }
        let tag = ID3Writer.makeTag(existing: existingID3, track: track, customArtworkData: customArtworkData,
                             additionalArtworkData: additionalArtworkData, isrc: isrc)
        chunks.append(Data("ID3 ".utf8))
        Bytes.appendBE32(UInt32(tag.count), to: &chunks)
        chunks.append(tag)
        if tag.count % 2 == 1 { chunks.append(0) }

        var output = Data("FORM".utf8)
        Bytes.appendBE32(UInt32(4 + chunks.count), to: &output)
        output.append(original.subdata(in: 8..<12))
        output.append(chunks)

        let tempOutput = url.deletingLastPathComponent()
            .appendingPathComponent("\(url.deletingPathExtension().lastPathComponent).ippm-\(UUID().uuidString).\(url.pathExtension)")
        try output.write(to: tempOutput, options: .atomic)
        try TagWriter.replaceFile(at: url, with: tempOutput)
    }
}
