import Foundation

/// RFC 1951 DEFLATE inflate and fixed-Huffman LZ77 deflate codec.
enum Deflate {
    private static let lengthBase: [Int] = [
        3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31,
        35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258
    ]
    private static let lengthExtraBits: [Int] = [
        0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2,
        3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0
    ]
    private static let distBase: [Int] = [
        1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193,
        257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577
    ]
    private static let distExtraBits: [Int] = [
        0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6,
        7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13
    ]
    private static let codeLengthOrder: [Int] = [
        16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15
    ]

    struct BitReader {
        let bytes: [UInt8]
        var byteIndex = 0
        var bitBuffer: UInt64 = 0
        var bitCount = 0

        init(_ data: Data) {
            self.bytes = Array(data)
        }

        mutating func ensure(_ n: Int) throws {
            while bitCount < n {
                guard byteIndex < bytes.count else {
                    throw ZipArchiveError.corruptedData("unexpected end of deflate stream")
                }
                bitBuffer |= UInt64(bytes[byteIndex]) << UInt64(bitCount)
                byteIndex += 1
                bitCount += 8
            }
        }

        mutating func readBits(_ n: Int) throws -> Int {
            if n == 0 { return 0 }
            try ensure(n)
            let value = Int(bitBuffer & ((1 << n) - 1))
            bitBuffer >>= n
            bitCount -= n
            return value
        }

        mutating func alignToByte() {
            let discard = bitCount & 7
            bitBuffer >>= discard
            bitCount -= discard
        }

        mutating func readAlignedBytes(_ count: Int) throws -> [UInt8] {
            alignToByte()
            var out: [UInt8] = []
            out.reserveCapacity(count)
            while out.count < count && bitCount >= 8 {
                out.append(UInt8(bitBuffer & 0xFF))
                bitBuffer >>= 8
                bitCount -= 8
            }
            let remaining = count - out.count
            guard byteIndex + remaining <= bytes.count else {
                throw ZipArchiveError.corruptedData("stored block truncated")
            }
            if remaining > 0 {
                out.append(contentsOf: bytes[byteIndex..<(byteIndex + remaining)])
                byteIndex += remaining
            }
            return out
        }
    }

    struct HuffmanTree {
        let maxBits: Int
        private var countByLen: [Int]
        private var symbols: [Int]
        private var offsets: [Int]

        init(lengths: [Int]) throws {
            let maxL = lengths.max() ?? 0
            self.maxBits = max(1, maxL)
            var counts = [Int](repeating: 0, count: self.maxBits + 1)
            for l in lengths where l > 0 {
                counts[l] += 1
            }
            var left = 1
            for len in 1...self.maxBits {
                left <<= 1
                left -= counts[len]
                if left < 0 {
                    throw ZipArchiveError.corruptedData("invalid Huffman tree")
                }
            }
            var offs = [Int](repeating: 0, count: self.maxBits + 1)
            var sum = 0
            for len in 1...self.maxBits {
                offs[len] = sum
                sum += counts[len]
            }
            var syms = [Int](repeating: 0, count: sum)
            var nextOff = offs
            for (symbol, len) in lengths.enumerated() where len > 0 {
                syms[nextOff[len]] = symbol
                nextOff[len] += 1
            }
            self.countByLen = counts
            self.offsets = offs
            self.symbols = syms
        }

        func decode(from reader: inout BitReader) throws -> Int {
            var code = 0
            var first = 0
            var index = 0
            for len in 1...maxBits {
                code |= try reader.readBits(1)
                let count = countByLen[len]
                if code - count < first {
                    return symbols[index + (code - first)]
                }
                index += count
                first += count
                first <<= 1
                code <<= 1
            }
            throw ZipArchiveError.corruptedData("invalid Huffman code")
        }
    }

    private static let fixedLitTree: HuffmanTree = {
        var lengths = [Int](repeating: 0, count: 288)
        for i in 0...143 { lengths[i] = 8 }
        for i in 144...255 { lengths[i] = 9 }
        for i in 256...279 { lengths[i] = 7 }
        for i in 280...287 { lengths[i] = 8 }
        return try! HuffmanTree(lengths: lengths)
    }()

    private static let fixedDistTree: HuffmanTree = {
        let lengths = [Int](repeating: 5, count: 32)
        return try! HuffmanTree(lengths: lengths)
    }()

    static func inflate(_ data: Data, expectedSize: Int) throws -> Data {
        var reader = BitReader(data)
        var out = [UInt8]()
        out.reserveCapacity(expectedSize)

        var bfinal = 0
        repeat {
            bfinal = try reader.readBits(1)
            let btype = try reader.readBits(2)
            switch btype {
            case 0:
                let header = try reader.readAlignedBytes(4)
                let len = Int(header[0]) | (Int(header[1]) << 8)
                let nlen = Int(header[2]) | (Int(header[3]) << 8)
                guard (len ^ 0xFFFF) == nlen else {
                    throw ZipArchiveError.corruptedData("stored block length mismatch")
                }
                let block = try reader.readAlignedBytes(len)
                out.append(contentsOf: block)
            case 1:
                try decodeCompressed(from: &reader, litTree: fixedLitTree, distTree: fixedDistTree, out: &out)
            case 2:
                let (litTree, distTree) = try readDynamicTrees(from: &reader)
                try decodeCompressed(from: &reader, litTree: litTree, distTree: distTree, out: &out)
            default:
                throw ZipArchiveError.corruptedData("reserved deflate block type 3")
            }
        } while bfinal == 0

        return Data(out)
    }

    private static func readDynamicTrees(from reader: inout BitReader) throws -> (HuffmanTree, HuffmanTree) {
        let hlit = try reader.readBits(5) + 257
        let hdist = try reader.readBits(5) + 1
        let hclen = try reader.readBits(4) + 4

        var clLengths = [Int](repeating: 0, count: 19)
        for i in 0..<hclen {
            clLengths[codeLengthOrder[i]] = try reader.readBits(3)
        }
        let clTree = try HuffmanTree(lengths: clLengths)

        let total = hlit + hdist
        var lengths = [Int]()
        lengths.reserveCapacity(total)
        while lengths.count < total {
            let sym = try clTree.decode(from: &reader)
            if sym < 16 {
                lengths.append(sym)
            } else if sym == 16 {
                guard let prev = lengths.last else {
                    throw ZipArchiveError.corruptedData("invalid repeat code in Huffman header")
                }
                let count = 3 + (try reader.readBits(2))
                for _ in 0..<count { lengths.append(prev) }
            } else if sym == 17 {
                let count = 3 + (try reader.readBits(3))
                for _ in 0..<count { lengths.append(0) }
            } else if sym == 18 {
                let count = 11 + (try reader.readBits(7))
                for _ in 0..<count { lengths.append(0) }
            } else {
                throw ZipArchiveError.corruptedData("invalid code length symbol \(sym)")
            }
        }
        guard lengths.count == total else {
            throw ZipArchiveError.corruptedData("code length overflow")
        }
        let litTree = try HuffmanTree(lengths: Array(lengths[0..<hlit]))
        let distTree = try HuffmanTree(lengths: Array(lengths[hlit..<total]))
        return (litTree, distTree)
    }

    private static func decodeCompressed(
        from reader: inout BitReader,
        litTree: HuffmanTree,
        distTree: HuffmanTree,
        out: inout [UInt8]
    ) throws {
        while true {
            let sym = try litTree.decode(from: &reader)
            if sym < 256 {
                out.append(UInt8(sym))
            } else if sym == 256 {
                return
            } else {
                let lenIndex = sym - 257
                guard lenIndex >= 0, lenIndex < lengthBase.count else {
                    throw ZipArchiveError.corruptedData("invalid length symbol \(sym)")
                }
                let length = lengthBase[lenIndex] + (try reader.readBits(lengthExtraBits[lenIndex]))
                let distSym = try distTree.decode(from: &reader)
                guard distSym >= 0, distSym < distBase.count else {
                    throw ZipArchiveError.corruptedData("invalid distance symbol \(distSym)")
                }
                let distance = distBase[distSym] + (try reader.readBits(distExtraBits[distSym]))
                guard distance > 0, distance <= out.count else {
                    throw ZipArchiveError.corruptedData("distance \(distance) out of bounds")
                }
                for _ in 0..<length {
                    out.append(out[out.count - distance])
                }
            }
        }
    }

    private struct BitWriter {
        var bytes: [UInt8] = []
        var bitBuffer: UInt64 = 0
        var bitCount = 0

        mutating func writeBits(_ value: UInt32, count: Int) {
            bitBuffer |= UInt64(value) << UInt64(bitCount)
            bitCount += count
            while bitCount >= 8 {
                bytes.append(UInt8(bitBuffer & 0xFF))
                bitBuffer >>= 8
                bitCount -= 8
            }
        }

        mutating func writeReversedCode(_ code: UInt32, bits: Int) {
            var rev: UInt32 = 0
            var c = code
            for _ in 0..<bits {
                rev = (rev << 1) | (c & 1)
                c >>= 1
            }
            writeBits(rev, count: bits)
        }

        mutating func finish() -> Data {
            if bitCount > 0 {
                bytes.append(UInt8(bitBuffer & 0xFF))
                bitBuffer = 0
                bitCount = 0
            }
            return Data(bytes)
        }
    }

    static func deflateFixed(_ data: Data) -> Data {
        let src = Array(data)
        var writer = BitWriter()
        writer.writeBits(1, count: 1) // BFINAL = 1
        writer.writeBits(1, count: 2) // BTYPE = 01 (fixed Huffman)

        func writeLiteral(_ b: UInt8) {
            let v = UInt32(b)
            if v <= 143 {
                writer.writeReversedCode(0b00110000 + v, bits: 8)
            } else {
                writer.writeReversedCode(0b110010000 + (v - 144), bits: 9)
            }
        }

        func writeLength(_ len: Int) {
            var idx = lengthBase.count - 1
            while idx > 0 && lengthBase[idx] > len { idx -= 1 }
            let sym = 257 + idx
            if sym <= 279 {
                writer.writeReversedCode(UInt32(sym - 256), bits: 7)
            } else {
                writer.writeReversedCode(0b11000000 + UInt32(sym - 280), bits: 8)
            }
            let extra = lengthExtraBits[idx]
            if extra > 0 {
                writer.writeBits(UInt32(len - lengthBase[idx]), count: extra)
            }
        }

        func writeDistance(_ dist: Int) {
            var idx = distBase.count - 1
            while idx > 0 && distBase[idx] > dist { idx -= 1 }
            writer.writeReversedCode(UInt32(idx), bits: 5)
            let extra = distExtraBits[idx]
            if extra > 0 {
                writer.writeBits(UInt32(dist - distBase[idx]), count: extra)
            }
        }

        // Fast 3-byte hash-chain LZ77
        let hashSize = 1 << 15
        let hashMask = hashSize - 1
        var head = [Int](repeating: -1, count: hashSize)
        var prev = [Int](repeating: -1, count: src.count)

        @inline(__always)
        func hash3(_ i: Int) -> Int {
            ((Int(src[i]) << 10) ^ (Int(src[i + 1]) << 5) ^ Int(src[i + 2])) & hashMask
        }

        var i = 0
        while i < src.count {
            var bestLen = 0
            var bestDist = 0
            if i + 3 <= src.count {
                let h = hash3(i)
                var candidate = head[h]
                prev[i] = candidate
                head[h] = i
                var steps = 0
                let minPos = max(0, i - 32768)
                while candidate >= minPos && steps < 32 {
                    if src[candidate] == src[i] && src[candidate + 1] == src[i + 1] && src[candidate + 2] == src[i + 2] {
                        let maxMatch = min(258, src.count - i)
                        var len = 3
                        while len < maxMatch && src[candidate + len] == src[i + len] {
                            len += 1
                        }
                        if len > bestLen {
                            bestLen = len
                            bestDist = i - candidate
                            if len == 258 { break }
                        }
                    }
                    candidate = prev[candidate]
                    steps += 1
                }
            }

            if bestLen >= 3 {
                writeLength(bestLen)
                writeDistance(bestDist)
                let end = min(i + bestLen, src.count - 2)
                var j = i + 1
                while j < end {
                    let h = hash3(j)
                    prev[j] = head[h]
                    head[h] = j
                    j += 1
                }
                i += bestLen
            } else {
                writeLiteral(src[i])
                i += 1
            }
        }

        // End of block (symbol 256: 7 bits 0000000)
        writer.writeReversedCode(0, bits: 7)
        return writer.finish()
    }
}
