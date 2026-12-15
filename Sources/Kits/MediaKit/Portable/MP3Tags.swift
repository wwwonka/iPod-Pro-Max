import Foundation
import LibraryKit

enum MP3Reader {
    private static let bitratesV1L3 = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 0]
    private static let bitratesV2L3 = [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160, 0]
    private static let bitratesV1L2 = [0, 32, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384, 0]
    private static let bitratesV1L1 = [0, 32, 64, 96, 128, 160, 192, 224, 256, 288, 320, 352, 384, 416, 448, 0]
    private static let bitratesV2L1 = [0, 32, 48, 56, 64, 80, 96, 112, 128, 144, 160, 176, 192, 224, 256, 0]

    static func read(_ file: RandomAccessFile, into md: inout ExtractedMetadata) {
        let tag = ID3Reader.tagSize(file)
        ID3Reader.readV2(file, into: &md)
        let hasV1 = ID3Reader.readV1(file, into: &md)
        let audioEnd = file.size - (hasV1 ? 128 : 0)
        readAudio(file, from: tag, audioEnd: audioEnd, into: &md)
    }

    struct FrameHeader {
        var versionBits: Int   // 3 = MPEG1, 2 = MPEG2, 0 = MPEG2.5
        var layer: Int         // 1, 2, 3
        var bitrate: Int       // kbit/s
        var sampleRate: Int
        var channelMode: Int
        var frameLength: Int

        var samplesPerFrame: Int {
            switch layer {
            case 1: return 384
            case 2: return 1152
            default: return versionBits == 3 ? 1152 : 576
            }
        }
    }

    static func parseHeader(_ b: [UInt8], _ o: Int) -> FrameHeader? {
        guard o + 4 <= b.count, b[o] == 0xFF, b[o + 1] & 0xE0 == 0xE0 else { return nil }
        let versionBits = Int(b[o + 1] >> 3) & 3
        let layerBits = Int(b[o + 1] >> 1) & 3
        let bitrateIndex = Int(b[o + 2] >> 4)
        let rateIndex = Int(b[o + 2] >> 2) & 3
        let padding = Int(b[o + 2] >> 1) & 1
        guard versionBits != 1, layerBits != 0, bitrateIndex != 0, bitrateIndex != 15, rateIndex != 3 else { return nil }
        let layer = 4 - layerBits
        let rates = [[11025, 12000, 8000], [], [22050, 24000, 16000], [44100, 48000, 32000]]
        let sampleRate = rates[versionBits][rateIndex]
        let table: [Int]
        switch (versionBits == 3, layer) {
        case (true, 1): table = bitratesV1L1
        case (true, 2): table = bitratesV1L2
        case (true, _): table = bitratesV1L3
        case (false, 1): table = bitratesV2L1
        default: table = bitratesV2L3
        }
        let bitrate = table[bitrateIndex]
        let frameLength: Int
        if layer == 1 {
            frameLength = (12 * bitrate * 1000 / sampleRate + padding) * 4
        } else {
            let coefficient = (layer == 3 && versionBits != 3) ? 72 : 144
            frameLength = coefficient * bitrate * 1000 / sampleRate + padding
        }
        guard frameLength > 4 else { return nil }
        return FrameHeader(versionBits: versionBits, layer: layer, bitrate: bitrate, sampleRate: sampleRate,
                           channelMode: Int(b[o + 3] >> 6), frameLength: frameLength)
    }

    /// Duration and bitrate from the first frame: Xing/Info or VBRI header for VBR files, else CBR maths.
    static func readAudio(_ file: RandomAccessFile, from start: Int, audioEnd: Int, into md: inout ExtractedMetadata) {
        let window = file.read(at: start, count: 64 * 1024)
        var o = 0
        var header: FrameHeader?
        // A real frame is followed by another one: checking both skips false syncs in junk data.
        while o + 4 <= window.count {
            if let h = parseHeader(window, o) {
                if o + h.frameLength + 4 > window.count || parseHeader(window, o + h.frameLength) != nil {
                    header = h
                    break
                }
            }
            o += 1
        }
        guard let h = header else { return }
        md.sampleRate = h.sampleRate
        let audioBytes = max(audioEnd - (start + o), 0)
        let frame = Array(window[o..<min(o + h.frameLength + 200, window.count)])
        let mono = h.channelMode == 3
        let sideInfo = h.versionBits == 3 ? (mono ? 17 : 32) : (mono ? 9 : 17)
        var frames = 0
        let xing = 4 + sideInfo
        if frame.count >= xing + 12, ["Xing", "Info"].contains(Bytes.fourCC(frame, xing)) {
            let flags = Bytes.be32(frame, xing + 4)
            if flags & 1 != 0 { frames = Bytes.be32(frame, xing + 8) }
        } else if frame.count >= 36 + 18, Bytes.fourCC(frame, 36) == "VBRI" {
            frames = Bytes.be32(frame, 36 + 14)
        }
        if frames > 0 {
            let seconds = Double(frames * h.samplesPerFrame) / Double(h.sampleRate)
            md.durationMs = Int((seconds * 1000).rounded())
            if seconds > 0 { md.bitrate = Int((Double(audioBytes) * 8 / seconds / 1000).rounded()) }
            return
        }
        // No VBR header: walk the frames in the window. All at one bitrate means CBR, where the byte
        // count gives the exact duration. Otherwise (VBR without a Xing header, rare) count every frame.
        var bitrates: [Int] = []
        var f = o
        while bitrates.count < 64, let fh = parseHeader(window, f) {
            bitrates.append(fh.bitrate)
            f += fh.frameLength
        }
        if Set(bitrates).count <= 1 {
            md.bitrate = h.bitrate
            if h.bitrate > 0 { md.durationMs = Int((Double(audioBytes) * 8 / Double(h.bitrate)).rounded()) }
            return
        }
        let frameCount = countFrames(file, from: start + o, end: audioEnd)
        if frameCount > 0 {
            let seconds = Double(frameCount * h.samplesPerFrame) / Double(h.sampleRate)
            md.durationMs = Int((seconds * 1000).rounded())
            md.bitrate = Int((Double(audioBytes) * 8 / seconds / 1000).rounded())
        }
    }

    /// Counts frames by hopping from header to header, reading the file in 1 MB chunks.
    static func countFrames(_ file: RandomAccessFile, from start: Int, end: Int) -> Int {
        var count = 0
        var position = start
        var chunkStart = -1
        var chunk: [UInt8] = []
        while position + 4 <= end {
            if position < chunkStart || position + 4 > chunkStart + chunk.count {
                chunkStart = position
                chunk = file.read(at: position, count: min(1 << 20, end - position))
                if chunk.count < 4 { break }
            }
            guard let fh = parseHeader(chunk, position - chunkStart) else {
                // Lost sync (junk between frames): look for the next header byte.
                position += 1
                continue
            }
            count += 1
            position += fh.frameLength
        }
        return count
    }
}

enum MP3Writer {
    static func write(
        url: URL,
        track: LibraryTrack,
        customArtworkData: Data?,
        additionalArtworkData: [Data]?,
        isrc: String?
    ) throws {
        let originalData = try Data(contentsOf: url)
        let audioOffset = ID3Writer.parseExistingHeader(in: originalData).audioOffset
        let audioBody = originalData.subdata(in: audioOffset..<originalData.count)
        let tag = ID3Writer.makeTag(existing: originalData, track: track, customArtworkData: customArtworkData,
                             additionalArtworkData: additionalArtworkData, isrc: isrc)

        var combined = Data(capacity: tag.count + audioBody.count)
        combined.append(tag)
        combined.append(audioBody)

        let token = UUID().uuidString
        let tempOutput = url.deletingLastPathComponent().appendingPathComponent("\(url.deletingPathExtension().lastPathComponent).ippm-\(token).mp3")
        try combined.write(to: tempOutput, options: .atomic)
        try TagWriter.replaceFile(at: url, with: tempOutput)
    }
}
