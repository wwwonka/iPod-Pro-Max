import Foundation
import iPodKit
import LibraryKit

enum FLACReader {
    static func read(_ file: RandomAccessFile, into md: inout ExtractedMetadata) {
        md.isLossless = true
        var o = ID3Reader.tagSize(file)
        if o > 0 { ID3Reader.readV2(file, into: &md) }
        guard file.read(at: o, count: 4) == Array("fLaC".utf8) else { return }
        o += 4
        var last = false
        while !last {
            let h = file.read(at: o, count: 4)
            guard h.count == 4 else { break }
            last = h[0] & 0x80 != 0
            let type = h[0] & 0x7F
            let length = Bytes.be24(h, 1)
            let start = o + 4
            o = start + length
            switch type {
            case 0:
                let b = file.read(at: start, count: length)
                guard b.count >= 18 else { continue }
                let rate = Int(b[10]) << 12 | Int(b[11]) << 4 | Int(b[12]) >> 4
                let samples = Int(b[13] & 0x0F) << 32 | Bytes.be32(b, 14)
                if rate > 0 {
                    md.sampleRate = rate
                    md.durationMs = Int((Double(samples) / Double(rate) * 1000).rounded())
                }
            case 4:
                VorbisComments.parse(file.read(at: start, count: length), into: &md)
            case 6:
                if let d = pictureData(fromBlock: file.read(at: start, count: length)) {
                    if md.artworkData == nil { md.artworkData = d }
                    else if md.collectAdditionalArtworks { md.additionalArtworks.append(d) }
                }
            default: break
            }
        }
    }

    /// The image inside a FLAC PICTURE block (also how Ogg files carry covers, base64-encoded).
    static func pictureData(fromBlock b: [UInt8]) -> Data? {
        var o = 4
        let mimeLength = Bytes.be32(b, o); o += 4 + mimeLength
        let descLength = Bytes.be32(b, o); o += 4 + descLength
        o += 16
        let length = Bytes.be32(b, o); o += 4
        guard length > 0, o + length <= b.count else { return nil }
        return Data(b[o..<(o + length)])
    }
}

enum FLACWriter {
    private static let flacManagedVorbisKeys: Set<String> = [
        "TITLE", "ARTIST", "ALBUM", "ALBUMARTIST", "ALBUM ARTIST", "ALBUM_ARTIST",
        "COMPOSER", "GROUPING", "CONTENTGROUP", "GENRE", "DATE", "YEAR", "ORIGINALDATE",
        "TRACKNUMBER", "TRACKTOTAL", "TOTALTRACKS", "DISCNUMBER", "DISCTOTAL", "TOTALDISCS",
        "COMMENT", "DESCRIPTION", "COMPILATION", "BPM", "ISRC",
        "LYRICS", "UNSYNCEDLYRICS", "UNSYNCEDLYRIC",
        "TITLESORT", "TITLE-SORT", "ALBUMSORT", "ALBUM-SORT",
        "ARTISTSORT", "ARTIST-SORT", "ALBUMARTISTSORT", "ALBUM_ARTIST-SORT",
        "COMPOSERSORT", "COMPOSER-SORT", MusicSection.tagKey,
    ]

    static func write(
        url: URL,
        track: LibraryTrack,
        customArtworkData: Data?,
        additionalArtworkData: [Data]?,
        isrc: String?,
        stripExistingNonTechnical: Bool
    ) throws {
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        let totalSize = Int(try input.seekToEnd())
        guard totalSize >= 42 else {
            throw IPodDBError.io("Invalid FLAC file: \(url.lastPathComponent)")
        }

        func readRange(_ offset: Int, _ count: Int) throws -> Data {
            guard offset >= 0, offset < totalSize, count > 0 else { return Data() }
            try input.seek(toOffset: UInt64(offset))
            return try input.read(upToCount: min(count, totalSize - offset)) ?? Data()
        }

        // Skip legacy leading ID3v2 header if present so standard fLaC blocks come cleanly first.
        var cursor = 0
        let probeHead = try readRange(0, 10)
        if probeHead.count == 10, probeHead[0] == 0x49, probeHead[1] == 0x44, probeHead[2] == 0x33 {
            let tagSize = Bytes.synchsafe(probeHead, 6)
            let hasFooter = (probeHead[5] & 0x10) != 0
            cursor = min(totalSize, 10 + tagSize + (hasFooter ? 10 : 0))
        }

        guard try readRange(cursor, 4) == Data("fLaC".utf8) else {
            throw IPodDBError.io("Not a valid FLAC stream: \(url.lastPathComponent)")
        }
        cursor += 4

        var nonCommentNonPaddingBlocks: [(type: UInt8, payload: Data)] = []
        var existingPictures: [Data] = []
        var existingVendor = "reference libFLAC"
        var existingComments: [(key: String, value: String)] = []
        var existingSection: MusicSection?
        var existingLyrics: [(key: String, value: String)] = []

        var isLast = false
        while !isLast, cursor + 4 <= totalSize {
            let header = try readRange(cursor, 4)
            guard header.count == 4 else { break }
            isLast = (header[0] & 0x80) != 0
            let blockType = header[0] & 0x7F
            let blockLen = Bytes.be24(header, 1)
            cursor += 4
            guard blockLen >= 0, cursor + blockLen <= totalSize else {
                throw IPodDBError.io("Corrupt FLAC metadata block in \(url.lastPathComponent)")
            }
            let payload = try readRange(cursor, blockLen)
            cursor += blockLen

            switch blockType {
            case 1:
                // PADDING: regenerated cleanly at end of metadata section.
                break
            case 4:
                let parsed = VorbisComments.read(payload)
                if let vendor = parsed.vendor, !vendor.isEmpty {
                    existingVendor = vendor
                }
                for (rawKey, val) in parsed.comments {
                    let upper = rawKey.uppercased()
                    if upper == MusicSection.tagKey, existingSection == nil {
                        existingSection = MusicSection(tagValue: val)
                    } else if ["LYRICS", "UNSYNCEDLYRICS", "UNSYNCEDLYRIC"].contains(upper),
                              LyricsText.isReal(val) {
                        existingLyrics.append((rawKey, val))
                    } else {
                        existingComments.append((rawKey, val))
                    }
                }
            case 6:
                existingPictures.append(payload)
            default:
                nonCommentNonPaddingBlocks.append((blockType, payload))
            }
        }

        let audioStart = cursor
        guard audioStart > 4, audioStart <= totalSize else {
            throw IPodDBError.io("Truncated FLAC file: \(url.lastPathComponent)")
        }

        let replaceArtworks = (customArtworkData != nil || additionalArtworkData != nil)
        let resolvedSection = track.section ?? (stripExistingNonTechnical ? nil : existingSection)

        var newComments: [(String, String)] = []
        func appendComment(_ key: String, _ value: String?) {
            guard let value, !value.isEmpty else { return }
            newComments.append((key, value))
        }

        appendComment("TITLE", track.title)
        appendComment("ARTIST", track.artist)
        appendComment("ALBUM", track.album)
        appendComment("ALBUMARTIST", track.albumArtist)
        appendComment("COMPOSER", track.composer)
        appendComment("GROUPING", track.grouping)
        appendComment("GENRE", track.genre)
        if track.year > 0 { appendComment("DATE", "\(track.year)") }
        if track.trackNumber > 0 { appendComment("TRACKNUMBER", "\(track.trackNumber)") }
        if track.trackCount > 0 { appendComment("TRACKTOTAL", "\(track.trackCount)") }
        if track.discNumber > 0 { appendComment("DISCNUMBER", "\(track.discNumber)") }
        if track.discCount > 0 { appendComment("DISCTOTAL", "\(track.discCount)") }
        if track.bpm > 0 { appendComment("BPM", "\(track.bpm)") }
        if track.compilation { appendComment("COMPILATION", "1") }
        appendComment("COMMENT", track.comment)
        appendComment("ISRC", isrc)
        appendComment("TITLESORT", track.sortTitle)
        appendComment("ALBUMSORT", track.sortAlbum)
        appendComment("ARTISTSORT", track.sortArtist)
        appendComment("ALBUMARTISTSORT", track.sortAlbumArtist)
        appendComment("COMPOSERSORT", track.sortComposer)
        if let resolvedSection {
            appendComment(MusicSection.tagKey, resolvedSection.tagValue)
        }

        if track.customLyrics == true {
            let plain = track.lyrics.map(LyricsText.strippedPlainText)
            if LyricsText.isReal(plain) {
                appendComment("LYRICS", plain)
            }
        } else if track.customLyrics == nil && !stripExistingNonTechnical {
            for (k, v) in existingLyrics {
                appendComment(k, v)
            }
        }

        for (rawKey, value) in existingComments {
            let upper = rawKey.uppercased()
            if replaceArtworks && (upper == "METADATA_BLOCK_PICTURE" || upper == "COVERART") {
                continue
            }
            if stripExistingNonTechnical {
                if upper.hasPrefix("REPLAYGAIN_") || upper == "ITUNES_CDDB_1" || upper == "SOUNDCHECK" {
                    newComments.append((rawKey, value))
                }
                continue
            }
            if !flacManagedVorbisKeys.contains(upper) {
                newComments.append((rawKey, value))
            }
        }

        var picturePayloads: [Data] = []
        if replaceArtworks {
            if let primary = customArtworkData, !primary.isEmpty {
                picturePayloads.append(makeFLACPictureBlock(imageData: primary, pictureType: 3))
            }
            if let additionalArtworkData {
                for extra in additionalArtworkData where !extra.isEmpty {
                    picturePayloads.append(makeFLACPictureBlock(imageData: extra, pictureType: 0))
                }
            }
        } else {
            picturePayloads = existingPictures
        }

        let vorbisPayload = VorbisComments.makeBlock(vendor: existingVendor, comments: newComments)

        var outBlocks: [(type: UInt8, payload: Data)] = []
        for b in nonCommentNonPaddingBlocks where b.type == 0 {
            outBlocks.append(b)
        }
        for b in nonCommentNonPaddingBlocks where b.type != 0 {
            outBlocks.append(b)
        }
        if vorbisPayload.count <= 0xFFFFFF {
            outBlocks.append((4, vorbisPayload))
        }
        for pic in picturePayloads where pic.count <= 0xFFFFFF {
            outBlocks.append((6, pic))
        }
        outBlocks.append((1, Data(count: 4096)))

        let token = UUID().uuidString
        let tempOutput = url.deletingLastPathComponent().appendingPathComponent("\(url.deletingPathExtension().lastPathComponent).ippm-\(token).flac")
        let fm = FileManager.default
        defer {
            if fm.fileExists(atPath: tempOutput.path) { try? fm.removeItem(at: tempOutput) }
        }

        fm.createFile(atPath: tempOutput.path, contents: nil)
        let out = try FileHandle(forWritingTo: tempOutput)
        do {
            try out.write(contentsOf: Data("fLaC".utf8))
            for (index, block) in outBlocks.enumerated() {
                let isLastOut = index == outBlocks.count - 1
                let len = block.payload.count
                let headerByte: UInt8 = (isLastOut ? 0x80 : 0x00) | (block.type & 0x7F)
                let hdr = Data([
                    headerByte,
                    UInt8((len >> 16) & 0xFF),
                    UInt8((len >> 8) & 0xFF),
                    UInt8(len & 0xFF),
                ])
                try out.write(contentsOf: hdr)
                try out.write(contentsOf: block.payload)
            }

            try input.seek(toOffset: UInt64(audioStart))
            let chunkBytes = 4 * 1024 * 1024
            while true {
                let chunk = try input.read(upToCount: chunkBytes) ?? Data()
                if chunk.isEmpty { break }
                try out.write(contentsOf: chunk)
            }
            try out.synchronize()
            try out.close()
        } catch {
            try? out.close()
            throw error
        }

        try TagWriter.replaceFile(at: url, with: tempOutput)
    }

    private static func makeFLACPictureBlock(imageData: Data, pictureType: UInt32) -> Data {
        let isPNG = imageData.starts(with: [0x89, 0x50, 0x4E, 0x47])
        let mime = Data((isPNG ? "image/png" : "image/jpeg").utf8)
        var data = Data(capacity: 32 + mime.count + imageData.count)
        Bytes.appendBE32(pictureType, to: &data)
        Bytes.appendBE32(UInt32(mime.count), to: &data)
        data.append(mime)
        Bytes.appendBE32(0, to: &data) // empty description
        Bytes.appendBE32(0, to: &data) // width (optional per spec)
        Bytes.appendBE32(0, to: &data) // height (optional per spec)
        Bytes.appendBE32(0, to: &data) // color depth
        Bytes.appendBE32(0, to: &data) // indexed color count
        Bytes.appendBE32(UInt32(imageData.count), to: &data)
        data.append(imageData)
        return data
    }
}
