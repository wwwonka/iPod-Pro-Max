import Foundation

enum WAVReader {
    static func read(_ file: RandomAccessFile, into md: inout ExtractedMetadata) {
        md.isLossless = true
        var o = 12
        var byteRate = 0
        while o + 8 <= file.size {
            let h = file.read(at: o, count: 8)
            let id = Bytes.fourCC(h, 0)
            let size = Bytes.le32(h, 4)
            let start = o + 8
            switch id {
            case "fmt ":
                let b = file.read(at: start, count: min(size, 40))
                md.sampleRate = Bytes.le32(b, 4)
                byteRate = Bytes.le32(b, 8)
                if Bytes.le16(b, 0) != 1 && Bytes.le16(b, 0) != 0xFFFE && Bytes.le16(b, 0) != 3 { md.isLossless = false }
            case "data":
                if byteRate > 0 { md.durationMs = Int((Double(size) / Double(byteRate) * 1000).rounded()) }
            case "LIST":
                let b = file.read(at: start, count: min(size, 64 * 1024))
                if Bytes.fourCC(b, 0) == "INFO" { readInfo(b, into: &md) }
            case "id3 ", "ID3 ":
                ID3Reader.readV2(file, at: start, into: &md)
            default: break
            }
            o = start + size + (size & 1)
        }
        if byteRate > 0 { md.bitrate = byteRate * 8 / 1000 }
    }

    private static func readInfo(_ b: [UInt8], into md: inout ExtractedMetadata) {
        var o = 4
        while o + 8 <= b.count {
            let id = Bytes.fourCC(b, o)
            let size = Bytes.le32(b, o + 4)
            let start = o + 8
            guard start + size <= b.count else { break }
            let raw = b[start..<(start + size)]
            let value = String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
            switch id {
            case "INAM": if md.title == nil { md.title = value }
            case "IART": if md.artist == nil { md.artist = value }
            case "IPRD": if md.album == nil { md.album = value }
            case "IGNR": if md.genre == nil { md.genre = value }
            case "ICMT": if md.comment == nil { md.comment = value }
            case "ICRD": if md.year == 0, let y = Int(value.prefix(4)) { md.year = y }
            case "ITRK", "IPRT": if md.trackNumber == 0 { md.trackNumber = TagText.pair(value).0 }
            default: break
            }
            o = start + size + (size & 1)
        }
    }
}
