import Foundation
import PluginKit

/// Content identity of the encoded audio stream alone, excluding tag blocks (ID3v1/v2, APEv2,
/// MP4 moov/udta/meta, FLAC metadata blocks, Ogg identification/comment packets and page headers,
/// WAV/AIFF metadata chunks). Editing tags, covers, or lyrics preserves this identity.
///
/// Uses up to three 256 KB windows (start, middle, end) plus the exact audio byte length so
/// scanning large lossless libraries remains fast while staying invariant to metadata edits.
public enum AudioFingerprint: Sendable {
    private static let windowBytes = 256 * 1024

    public struct ByteSlice: Equatable, Sendable {
        public var offset: Int
        public var count: Int
        public init(offset: Int, count: Int) {
            self.offset = offset
            self.count = count
        }
    }

    public static func read(_ url: URL) throws -> String {
        let file = try RandomAccessFile(url: url)
        defer { file.close() }
        let slices = audioSlices(in: file, pathExtension: url.pathExtension.lowercased())
        let totalBytes = slices.reduce(0) { $0 + $1.count }
        var hasher = SHA256()
        var lenBE = UInt64(totalBytes).bigEndian
        withUnsafeBytes(of: &lenBE) { raw in
            hasher.update(data: Data(raw))
        }
        try sample(slices, totalBytes: totalBytes, from: file) { chunk in
            if Task.isCancelled { throw CancellationError() }
            hasher.update(data: chunk)
        }
        let hex = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return "audio:sha256:\(totalBytes):\(hex)"
    }

    static func audioSlices(in file: RandomAccessFile, pathExtension ext: String) -> [ByteSlice] {
        guard file.size > 0 else { return [] }
        let head = file.read(at: 0, count: 12)
        if head.starts(with: Array("fLaC".utf8)) || (head.starts(with: Array("ID3".utf8)) && ext == "flac") {
            let slices = flacSlices(file)
            if !slices.isEmpty { return slices }
        } else if head.count >= 8, Array(head[4..<8]) == Array("ftyp".utf8) || ["m4a", "m4b", "m4p", "mp4", "m4v", "mov"].contains(ext) {
            let slices = mp4Slices(file)
            if !slices.isEmpty { return slices }
        } else if head.starts(with: Array("OggS".utf8)) {
            let slices = oggSlices(file)
            if !slices.isEmpty { return slices }
        } else if head.starts(with: Array("RIFF".utf8)), head.count >= 12, Array(head[8..<12]) == Array("WAVE".utf8) {
            let slices = wavSlices(file)
            if !slices.isEmpty { return slices }
        } else if head.starts(with: Array("FORM".utf8)), head.count >= 12, ["AIFF", "AIFC"].contains(String(decoding: head[8..<12], as: UTF8.self)) {
            let slices = aiffSlices(file)
            if !slices.isEmpty { return slices }
        } else {
            let slices = mp3Slices(file)
            if !slices.isEmpty { return slices }
        }
        return [ByteSlice(offset: 0, count: file.size)]
    }

    private static func mp3Slices(_ file: RandomAccessFile) -> [ByteSlice] {
        let start = min(ID3Reader.tagSize(file), file.size)
        var end = file.size
        if end - start >= 128 {
            let tail = file.read(at: end - 128, count: 3)
            if tail == Array("TAG".utf8) { end -= 128 }
        }
        if end - start >= 32 {
            let ape = file.read(at: end - 32, count: 32)
            if ape.count == 32, ape.starts(with: Array("APETAGEX".utf8)) {
                let tagSize = Bytes.le32(ape, 12)
                let flags = UInt32(bitPattern: Int32(truncatingIfNeeded: Bytes.le32(ape, 20)))
                let hasHeader = (flags & 0x8000_0000) != 0
                let totalAPE = tagSize + (hasHeader ? 32 : 0)
                if tagSize >= 32, totalAPE <= end - start {
                    end -= totalAPE
                }
            }
        }
        guard end > start else { return [] }
        return [ByteSlice(offset: start, count: end - start)]
    }

    private static func flacSlices(_ file: RandomAccessFile) -> [ByteSlice] {
        var o = ID3Reader.tagSize(file)
        guard file.read(at: o, count: 4) == Array("fLaC".utf8) else { return [] }
        o += 4
        var last = false
        while !last, o + 4 <= file.size {
            let h = file.read(at: o, count: 4)
            guard h.count == 4 else { return [] }
            last = (h[0] & 0x80) != 0
            let length = Bytes.be24(h, 1)
            o += 4 + length
        }
        guard last, o < file.size else { return [] }
        return [ByteSlice(offset: o, count: file.size - o)]
    }

    private static func mp4Slices(_ file: RandomAccessFile) -> [ByteSlice] {
        var slices: [ByteSlice] = []
        var o = 0
        while o + 8 <= file.size {
            let h = file.read(at: o, count: 16)
            guard h.count >= 8 else { break }
            var size = Bytes.be32(h, 0)
            let type = Bytes.fourCC(h, 4)
            var header = 8
            if size == 1 { size = Bytes.be64(h, 8); header = 16 }
            else if size == 0 { size = file.size - o }
            guard size >= header, size <= file.size - o else { break }
            if type == "mdat", size > header {
                slices.append(ByteSlice(offset: o + header, count: size - header))
            }
            o += size
        }
        return slices
    }

    private static func oggSlices(_ file: RandomAccessFile) -> [ByteSlice] {
        var slices: [ByteSlice] = []
        var o = 0
        var packetsSkipped = 0
        while o + 27 <= file.size {
            let h = file.read(at: o, count: 27)
            guard h.count == 27, h.starts(with: Array("OggS".utf8)) else { break }
            let segments = Int(h[26])
            let table = file.read(at: o + 27, count: segments)
            guard table.count == segments else { break }
            let dataStart = o + 27 + segments
            let pageLength = table.reduce(0) { $0 + Int($1) }
            guard dataStart + pageLength <= file.size else { break }

            if packetsSkipped >= 2 {
                if pageLength > 0 {
                    if let last = slices.last, last.offset + last.count == dataStart {
                        slices[slices.count - 1].count += pageLength
                    } else {
                        slices.append(ByteSlice(offset: dataStart, count: pageLength))
                    }
                }
            } else {
                var segOffset = 0
                for segLenByte in table {
                    let segLen = Int(segLenByte)
                    if packetsSkipped >= 2, segLen > 0 {
                        let absOff = dataStart + segOffset
                        if let last = slices.last, last.offset + last.count == absOff {
                            slices[slices.count - 1].count += segLen
                        } else {
                            slices.append(ByteSlice(offset: absOff, count: segLen))
                        }
                    } else if segLenByte < 255 {
                        packetsSkipped += 1
                    }
                    segOffset += segLen
                }
            }
            o = dataStart + pageLength
        }
        return slices
    }

    private static func wavSlices(_ file: RandomAccessFile) -> [ByteSlice] {
        var slices: [ByteSlice] = []
        var o = 12
        while o + 8 <= file.size {
            let h = file.read(at: o, count: 8)
            guard h.count == 8 else { break }
            let id = Bytes.fourCC(h, 0)
            let size = Bytes.le32(h, 4)
            let start = o + 8
            guard size >= 0, start <= file.size else { break }
            let actual = min(size, file.size - start)
            if id == "data", actual > 0 {
                slices.append(ByteSlice(offset: start, count: actual))
            }
            o = start + size + (size & 1)
        }
        return slices
    }

    private static func aiffSlices(_ file: RandomAccessFile) -> [ByteSlice] {
        var slices: [ByteSlice] = []
        var o = 12
        while o + 8 <= file.size {
            let h = file.read(at: o, count: 8)
            guard h.count == 8 else { break }
            let id = Bytes.fourCC(h, 0)
            let size = Bytes.be32(h, 4)
            let start = o + 8
            guard size >= 0, start <= file.size else { break }
            let actual = min(size, file.size - start)
            if id == "SSND", actual > 8 {
                slices.append(ByteSlice(offset: start + 8, count: actual - 8))
            }
            o = start + size + (size & 1)
        }
        return slices
    }

    private static func sample(_ slices: [ByteSlice], totalBytes: Int, from file: RandomAccessFile, feed: (Data) throws -> Void) throws {
        guard totalBytes > 0 else { return }
        let ranges: [Range<Int>]
        if totalBytes <= windowBytes * 3 {
            ranges = [0..<totalBytes]
        } else {
            let mid = (totalBytes - windowBytes) / 2
            ranges = [
                0..<windowBytes,
                mid..<(mid + windowBytes),
                (totalBytes - windowBytes)..<totalBytes,
            ]
        }
        for target in ranges {
            var logicalPos = 0
            for slice in slices {
                let sliceEnd = logicalPos + slice.count
                if sliceEnd > target.lowerBound && logicalPos < target.upperBound {
                    let overlapStart = max(logicalPos, target.lowerBound)
                    let overlapEnd = min(sliceEnd, target.upperBound)
                    let fileOffset = slice.offset + (overlapStart - logicalPos)
                    let count = overlapEnd - overlapStart
                    if count > 0 {
                        let bytes = file.read(at: fileOffset, count: count)
                        try feed(Data(bytes))
                    }
                }
                logicalPos = sliceEnd
                if logicalPos >= target.upperBound { break }
            }
        }
    }
}
