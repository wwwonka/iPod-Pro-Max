import Foundation
import iPodKit
import LibraryKit

enum ID3Reader {
    /// Size of the ID3v2 tag at `offset` (header and footer included), or 0 when there is none.
    static func tagSize(_ file: RandomAccessFile, at offset: Int = 0) -> Int {
        let h = file.read(at: offset, count: 10)
        guard h.count == 10, h.starts(with: Array("ID3".utf8)) else { return 0 }
        let footer = h[5] & 0x10 != 0 ? 10 : 0
        return 10 + Bytes.synchsafe(h, 6) + footer
    }

    /// Parses the ID3v2 tag at `offset` into `md`. Returns false when there is no tag there.
    @discardableResult
    static func readV2(_ file: RandomAccessFile, at offset: Int = 0, into md: inout ExtractedMetadata) -> Bool {
        let h = file.read(at: offset, count: 10)
        guard h.count == 10, h.starts(with: Array("ID3".utf8)) else { return false }
        let version = h[3]
        let flags = h[5]
        let size = Bytes.synchsafe(h, 6)
        guard version >= 2, version <= 4, size > 0 else { return false }
        var body = file.read(at: offset + 10, count: size)
        if version < 4, flags & 0x80 != 0 { body = deunsynchronize(body) }
        var pos = 0
        if flags & 0x40 != 0, version >= 3 {
            let extSize = version == 4 ? Bytes.synchsafe(body, 0) : Bytes.be32(body, 0) + 4
            pos = min(extSize, body.count)
        }
        var comments: [(desc: String, text: String)] = []
        var pictures: [(type: UInt8, data: [UInt8])] = []
        var originalYear = 0
        let idLength = version == 2 ? 3 : 4
        let headerLength = version == 2 ? 6 : 10
        while pos + headerLength <= body.count {
            let idBytes = body[pos..<(pos + idLength)]
            if idBytes.first == 0 { break }
            let id = String(decoding: idBytes, as: Unicode.ASCII.self)
            let frameSize: Int
            var formatFlags: UInt8 = 0
            switch version {
            case 2: frameSize = Bytes.be24(body, pos + 3)
            case 3: frameSize = Bytes.be32(body, pos + 4); formatFlags = body[pos + 9]
            default: frameSize = Bytes.synchsafe(body, pos + 4); formatFlags = body[pos + 9]
            }
            let start = pos + headerLength
            guard frameSize > 0, start + frameSize <= body.count else { break }
            var data = Array(body[start..<(start + frameSize)])
            pos = start + frameSize
            if version == 3, formatFlags & 0xC0 != 0 { continue } // compressed or encrypted
            if version == 4 {
                if formatFlags & 0x0C != 0 { continue }
                if formatFlags & 0x01 != 0, data.count >= 4 { data.removeFirst(4) } // data length indicator
                if formatFlags & 0x02 != 0 { data = deunsynchronize(data) }
            }
            guard !data.isEmpty else { continue }
            if id == "TDOR" || id == "TORY" {
                originalYear = Int(text(data).prefix(4)) ?? 0
                continue
            }
            apply(id: id, data: data, version: version, md: &md, comments: &comments, pictures: &pictures)
        }
        // The original release year only stands in when the recording year is missing (as AVFoundation does).
        if md.year == 0 { md.year = originalYear }
        if md.comment == nil {
            md.comment = (comments.first { $0.desc.isEmpty } ?? comments.first { !$0.desc.hasPrefix("iTun") })?.text
        }
        if !pictures.isEmpty {
            let primaryIndex = pictures.firstIndex(where: { $0.type == 3 }) ?? 0
            if md.artworkData == nil {
                md.artworkData = Data(pictures[primaryIndex].data)
            }
            if md.collectAdditionalArtworks {
                for (index, pic) in pictures.enumerated() where index != primaryIndex && !pic.data.isEmpty {
                    md.additionalArtworks.append(Data(pic.data))
                }
            }
        }
        return true
    }

    private static func text(_ data: [UInt8]) -> String {
        TagText.firstValue(TagText.decode(data[1...], encoding: data[0]))
    }

    private static func apply(id: String, data: [UInt8], version: UInt8, md: inout ExtractedMetadata,
                              comments: inout [(desc: String, text: String)], pictures: inout [(type: UInt8, data: [UInt8])]) {
        switch id {
        case "TIT2", "TT2": if md.title == nil { md.title = text(data) }
        case "TPE1", "TP1": if md.artist == nil { md.artist = text(data) }
        case "TALB", "TAL": if md.album == nil { md.album = text(data) }
        case "TPE2", "TP2": if md.albumArtist == nil { md.albumArtist = text(data) }
        case "TCON", "TCO": if md.genre == nil { md.genre = text(data) }
        case "TCOM", "TCM": if md.composer == nil { md.composer = text(data) }
        case "TIT1", "TT1", "GRP1": if md.grouping == nil { md.grouping = text(data) }
        case "TYER", "TYE", "TDRC":
            let s = text(data)
            if md.year == 0, let y = Int(s.prefix(4)) { md.year = y }
            if md.releaseDate == nil { md.releaseDate = DateParsing.parseISO(s) }
        case "TRCK", "TRK":
            if md.trackNumber == 0 { let p = TagText.pair(text(data)); md.trackNumber = p.0; md.trackCount = p.1 }
        case "TPOS", "TPA":
            if md.discNumber == 0 { let p = TagText.pair(text(data)); md.discNumber = p.0; md.discCount = p.1 }
        case "TBPM", "TBP": if md.bpm == 0 { md.bpm = Int(Double(text(data)) ?? 0) }
        case "TCMP", "TCP": md.compilation = (Int(text(data)) ?? 0) != 0
        case "TLEN", "TLE":
            if md.durationMs == 0, let ms = Int(text(data).trimmingCharacters(in: .whitespaces)) { md.durationMs = ms }
        case "PCST": md.isPodcast = true
        case "COMM", "COM":
            guard data.count > 4 else { return }
            let enc = data[0]
            let (descEnd, textStart) = TagText.terminatorEnd(data, from: 4, encoding: enc)
            let desc = TagText.decode(data[4..<descEnd], encoding: enc)
            let body = TagText.decode(data[min(textStart, data.count)...], encoding: enc)
            comments.append((desc, TagText.firstValue(body)))
        case "USLT", "ULT":
            guard data.count > 4 else { return }
            let enc = data[0]
            let (_, textStart) = TagText.terminatorEnd(data, from: 4, encoding: enc)
            let lyrics = TagText.decode(data[min(textStart, data.count)...], encoding: enc)
            if LyricsText.isReal(lyrics) { md.hasLyrics = true }
        case "TXXX", "TXX":
            guard !data.isEmpty else { return }
            let enc = data[0]
            let (descEnd, textStart) = TagText.terminatorEnd(data, from: 1, encoding: enc)
            let desc = TagText.decode(data[1..<descEnd], encoding: enc).trimmingCharacters(in: .whitespacesAndNewlines)
            if desc.caseInsensitiveCompare(MusicSection.tagKey) == .orderedSame {
                let value = TagText.decode(data[min(textStart, data.count)...], encoding: enc)
                if md.section == nil { md.section = MusicSection(tagValue: value) }
            }
        case "APIC":
            guard data.count > 3 else { return }
            let enc = data[0]
            var i = 1
            while i < data.count && data[i] != 0 { i += 1 } // MIME type, always Latin-1
            i += 1
            guard i < data.count else { return }
            let type = data[i]
            let (_, imageStart) = TagText.terminatorEnd(data, from: i + 1, encoding: enc)
            if imageStart < data.count { pictures.append((type, Array(data[imageStart...]))) }
        case "PIC":
            guard data.count > 6 else { return }
            let enc = data[0]
            let type = data[4]
            let (_, imageStart) = TagText.terminatorEnd(data, from: 5, encoding: enc)
            if imageStart < data.count { pictures.append((type, Array(data[imageStart...]))) }
        default: break
        }
    }

    /// Removes the 0x00 inserted after every 0xFF by ID3 unsynchronisation.
    static func deunsynchronize(_ b: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(b.count)
        var i = 0
        while i < b.count {
            out.append(b[i])
            if b[i] == 0xFF, i + 1 < b.count, b[i + 1] == 0 { i += 2 } else { i += 1 }
        }
        return out
    }

    /// ID3v1 (last 128 bytes): only fills what the ID3v2 tag left empty.
    static func readV1(_ file: RandomAccessFile, into md: inout ExtractedMetadata) -> Bool {
        guard file.size >= 128 else { return false }
        let t = file.read(at: file.size - 128, count: 128)
        guard t.count == 128, t.starts(with: Array("TAG".utf8)) else { return false }
        func field(_ r: Range<Int>) -> String? {
            let slice = t[r]
            let end = slice.firstIndex(of: 0) ?? slice.endIndex
            let s = TagText.latin1(t[slice.startIndex..<end]).trimmingCharacters(in: .whitespaces)
            return s.isEmpty ? nil : s
        }
        if md.title == nil { md.title = field(3..<33) }
        if md.artist == nil { md.artist = field(33..<63) }
        if md.album == nil { md.album = field(63..<93) }
        if md.year == 0, let y = field(93..<97).flatMap({ Int($0) }) { md.year = y }
        if md.comment == nil { md.comment = field(97..<(t[125] == 0 ? 125 : 127)) }
        if md.trackNumber == 0, t[125] == 0, t[126] != 0 { md.trackNumber = Int(t[126]) }
        if md.genre == nil, t[127] != 255 { md.genre = ID3Genres.name(forIndex: Int(t[127])) }
        return true
    }
}

enum ID3Writer {
    /// A complete ID3v2.4 tag for the track. `existing` is the file's current tag (or data starting
    /// with it): its pictures, ReplayGain, lyrics and section survive unless the edit replaces them.
    static func makeTag(
        existing: Data,
        track: LibraryTrack,
        customArtworkData: Data?,
        additionalArtworkData: [Data]?,
        isrc: String?
    ) -> Data {
        let (_, existingAPICs, replayGainFrames, existingLyrics, existingSection) = parseExistingHeader(in: existing)

        var frames = Data()
        func appendText(_ id: String, _ value: String?) {
            guard let value, !value.isEmpty else { return }
            var payload = Data([0x03]) // UTF-8
            payload.append(Data(value.utf8))
            frames.append(makeID3v24Frame(id: id, payload: payload))
        }

        appendText("TIT2", track.title)
        appendText("TPE1", track.artist)
        appendText("TALB", track.album)
        appendText("TPE2", track.albumArtist)
        appendText("TCOM", track.composer)
        appendText("TIT1", track.grouping)
        appendText("TCON", track.genre)
        if track.year > 0 { appendText("TDRC", "\(track.year)") }
        let trackStr = TagText.fraction(track.trackNumber, total: track.trackCount)
        if !trackStr.isEmpty { appendText("TRCK", trackStr) }
        let discStr = TagText.fraction(track.discNumber, total: track.discCount)
        if !discStr.isEmpty { appendText("TPOS", discStr) }
        if track.bpm > 0 { appendText("TBPM", "\(track.bpm)") }
        if track.compilation { appendText("TCMP", "1") }
        appendText("TSRC", isrc)
        appendText("TSOT", track.sortTitle)
        appendText("TSOA", track.sortAlbum)
        appendText("TSOP", track.sortArtist)
        appendText("TSO2", track.sortAlbumArtist)
        appendText("TSOC", track.sortComposer)
        if let section = track.section ?? existingSection {
            var payload = Data([0x03])
            payload.append(Data(MusicSection.tagKey.utf8))
            payload.append(0x00)
            payload.append(Data(section.tagValue.utf8))
            frames.append(makeID3v24Frame(id: "TXXX", payload: payload))
        }
        for rg in replayGainFrames {
            frames.append(makeID3v24Frame(id: rg.id, payload: rg.payload))
        }

        if let comment = track.comment, !comment.isEmpty {
            var payload = Data([0x03])
            payload.append(Data("eng".utf8))
            payload.append(0x00) // empty description
            payload.append(Data(comment.utf8))
            frames.append(makeID3v24Frame(id: "COMM", payload: payload))
        }

        // Lyrics typed in the editor replace the file's; otherwise the file's real lyrics stay.
        // An empty lyrics frame is never written.
        if track.customLyrics == true {
            if let raw = track.lyrics {
                let plain = LyricsText.strippedPlainText(raw)
                if LyricsText.isReal(plain) {
                    var payload = Data([0x03])
                    payload.append(Data("eng".utf8))
                    payload.append(0x00) // empty descriptor
                    payload.append(Data(plain.utf8))
                    frames.append(makeID3v24Frame(id: "USLT", payload: payload))
                }
            }
        } else {
            for payload in existingLyrics { frames.append(makeID3v24Frame(id: "USLT", payload: payload)) }
        }

        func appendAPIC(_ imageData: Data, pictureType: UInt8) {
            let mime = imageData.starts(with: [0x89, 0x50, 0x4E, 0x47]) ? "image/png" : "image/jpeg"
            var payload = Data([0x00]) // Latin-1 mime
            payload.append(Data(mime.utf8))
            payload.append(0x00)
            payload.append(pictureType)
            payload.append(0x00) // empty description
            payload.append(imageData)
            frames.append(makeID3v24Frame(id: "APIC", payload: payload))
        }

        if let additionalArtworkData {
            if let artworkData = customArtworkData, !artworkData.isEmpty {
                appendAPIC(artworkData, pictureType: 0x03)
            }
            for extra in additionalArtworkData where !extra.isEmpty {
                appendAPIC(extra, pictureType: 0x00)
            }
        } else if let artworkData = customArtworkData {
            if !artworkData.isEmpty {
                appendAPIC(artworkData, pictureType: 0x03)
            }
        } else {
            for apicPayload in existingAPICs {
                frames.append(makeID3v24Frame(id: "APIC", payload: apicPayload))
            }
        }

        var header = Data([0x49, 0x44, 0x33, 0x04, 0x00, 0x00]) // "ID3" v2.4.0 flags=0
        header.append(encodeSynchsafe32(UInt32(frames.count)))
        return header + frames
    }

    static func parseExistingHeader(in data: Data) -> (audioOffset: Int, apicPayloads: [Data], replayGain: [(id: String, payload: Data)], lyrics: [Data], section: MusicSection?) {
        guard data.count >= 10, data[0] == 0x49, data[1] == 0x44, data[2] == 0x33 else {
            return (0, [], [], [], nil)
        }
        let majorVersion = data[3]
        let flags = data[5]
        let tagSize = Bytes.synchsafe(data, 6)
        let hasFooter = (flags & 0x10) != 0
        let totalEnd = min(data.count, 10 + tagSize + (hasFooter ? 10 : 0))

        var apics: [Data] = []
        var replayGain: [(id: String, payload: Data)] = []
        var lyrics: [Data] = []
        var section: MusicSection? = nil
        var cursor = 10
        // Skip extended header if present (bit 6)
        if (flags & 0x40) != 0, cursor + 4 <= totalEnd {
            let extSize = majorVersion >= 4 ? Bytes.synchsafe(data, cursor) : Bytes.be32(data, cursor)
            cursor += max(4, extSize)
        }

        while cursor + 10 <= totalEnd {
            if data[cursor] == 0 { break } // padding
            guard let frameID = String(bytes: data[cursor..<(cursor + 4)], encoding: .ascii) else { break }
            let frameSize = majorVersion >= 4 ? Bytes.synchsafe(data, cursor + 4) : Bytes.be32(data, cursor + 4)
            let bodyStart = cursor + 10
            let bodyEnd = bodyStart + frameSize
            guard frameSize > 0, bodyEnd <= totalEnd else { break }
            let payload = data.subdata(in: bodyStart..<bodyEnd)
            if frameID == "APIC" {
                apics.append(payload)
            } else if frameID == "USLT", payload.count > 4 {
                let bytes = [UInt8](payload)
                let (_, textStart) = TagText.terminatorEnd(bytes, from: 4, encoding: bytes[0])
                if LyricsText.isReal(TagText.decode(bytes[min(textStart, bytes.count)...], encoding: bytes[0])) { lyrics.append(payload) }
            } else if frameID == "RVA2" {
                replayGain.append((id: "RVA2", payload: payload))
            } else if frameID == "TXXX", !payload.isEmpty {
                let bytes = [UInt8](payload)
                let enc = bytes[0]
                let (descEnd, textStart) = TagText.terminatorEnd(bytes, from: 1, encoding: enc)
                let desc = TagText.decode(bytes[1..<descEnd], encoding: enc).trimmingCharacters(in: .whitespacesAndNewlines)
                if desc.uppercased().contains("REPLAYGAIN_") {
                    replayGain.append((id: "TXXX", payload: payload))
                } else if desc.caseInsensitiveCompare(MusicSection.tagKey) == .orderedSame {
                    let val = TagText.decode(bytes[min(textStart, bytes.count)...], encoding: enc)
                    if section == nil { section = MusicSection(tagValue: val) }
                }
            }
            cursor = bodyEnd
        }
        return (totalEnd, apics, replayGain, lyrics, section)
    }

    private static func makeID3v24Frame(id: String, payload: Data) -> Data {
        var frame = Data(capacity: 10 + payload.count)
        frame.append(contentsOf: id.utf8.prefix(4))
        frame.append(encodeSynchsafe32(UInt32(payload.count)))
        frame.append(contentsOf: [0x00, 0x00]) // flags
        frame.append(payload)
        return frame
    }

    private static func encodeSynchsafe32(_ value: UInt32) -> Data {
        Data([
            UInt8((value >> 21) & 0x7F),
            UInt8((value >> 14) & 0x7F),
            UInt8((value >> 7) & 0x7F),
            UInt8(value & 0x7F),
        ])
    }
}
