import Foundation

enum OggReader {
    static func read(_ file: RandomAccessFile, into md: inout ExtractedMetadata) {
        // Assemble the first packets (identification, comments); covers can span many pages.
        var packets: [[UInt8]] = []
        var current: [UInt8] = []
        var o = 0
        let limit = min(file.size, 16 * 1024 * 1024)
        pages: while o + 27 <= limit && packets.count < 2 {
            let h = file.read(at: o, count: 27 + 255)
            guard h.count >= 27, h.starts(with: Array("OggS".utf8)) else { break }
            let segments = Int(h[26])
            let table = Array(h[27..<min(27 + segments, h.count)])
            let dataStart = o + 27 + segments
            let pageLength = table.reduce(0) { $0 + Int($1) }
            let page = file.read(at: dataStart, count: pageLength)
            var p = 0
            for length in table {
                let end = min(p + Int(length), page.count)
                current += page[p..<end]
                p = end
                if length < 255 {
                    packets.append(current)
                    current = []
                    if packets.count == 2 { break pages }
                }
            }
            o = dataStart + pageLength
        }
        guard let ident = packets.first else { return }
        var rate = 0
        var preSkip = 0
        let isOpus = ident.starts(with: Array("OpusHead".utf8))
        if isOpus {
            preSkip = Bytes.le16(ident, 10)
            rate = 48000
            md.sampleRate = Bytes.le32(ident, 12) > 0 ? Bytes.le32(ident, 12) : 48000
        } else if ident.count >= 16, ident[0] == 1, Array(ident[1..<7]) == Array("vorbis".utf8) {
            rate = Bytes.le32(ident, 12)
            md.sampleRate = rate
            // Signed in the Vorbis header: 0 or -1 means "not set".
            let nominal = Int(Int32(truncatingIfNeeded: Bytes.le32(ident, 20)))
            if nominal > 0 { md.bitrate = nominal / 1000 }
        }
        if packets.count > 1 {
            let c = packets[1]
            if isOpus, c.starts(with: Array("OpusTags".utf8)) {
                VorbisComments.parse(Array(c[8...]), into: &md)
            } else if c.count > 7, c[0] == 3, Array(c[1..<7]) == Array("vorbis".utf8) {
                VorbisComments.parse(Array(c[7...]), into: &md)
            }
        }
        // Duration: granule position of the last page.
        guard rate > 0 else { return }
        let tailStart = max(file.size - 64 * 1024, 0)
        let tail = file.read(at: tailStart, count: file.size - tailStart)
        var i = tail.count - 27
        while i >= 0 {
            if tail[i] == 0x4F, tail[i + 1] == 0x67, tail[i + 2] == 0x67, tail[i + 3] == 0x53 {
                let granule = Bytes.le64(tail, i + 6)
                if granule > 0 {
                    md.durationMs = Int((Double(max(granule - preSkip, 0)) / Double(rate) * 1000).rounded())
                    break
                }
            }
            i -= 1
        }
    }
}
