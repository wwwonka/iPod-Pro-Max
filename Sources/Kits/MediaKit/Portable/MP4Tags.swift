import Foundation
import iPodKit
import LibraryKit

enum MP4Reader {
    private struct Atom {
        var type: String
        var start: Int      // first byte of the atom
        var dataStart: Int  // first byte after the header
        var end: Int
    }

    /// Children of [from, to) read straight from the file (moov can be anywhere, and big).
    private static func atoms(_ file: RandomAccessFile, from: Int, to: Int) -> [Atom] {
        var result: [Atom] = []
        var o = from
        while o + 8 <= to {
            let h = file.read(at: o, count: 16)
            guard h.count >= 8 else { break }
            var size = Bytes.be32(h, 0)
            let type = Bytes.fourCC(h, 4)
            var header = 8
            if size == 1 { size = Bytes.be64(h, 8); header = 16 }
            else if size == 0 { size = to - o }
            // `size <= to - o`, not `o + size <= to`: a damaged 64-bit size would overflow and trap.
            guard size >= header, size <= to - o else { break }
            result.append(Atom(type: type, start: o, dataStart: o + header, end: o + size))
            o += size
        }
        return result
    }

    private static func atoms(in b: [UInt8], from: Int, to: Int) -> [(type: String, data: Range<Int>)] {
        var result: [(String, Range<Int>)] = []
        var o = from
        while o + 8 <= to {
            var size = Bytes.be32(b, o)
            let type = Bytes.fourCC(b, o + 4)
            var header = 8
            if size == 1 { size = Bytes.be64(b, o + 8); header = 16 } else if size == 0 { size = to - o }
            // `size <= to - o`, not `o + size <= to`: a damaged 64-bit size would overflow and trap.
            guard size >= header, size <= to - o else { break }
            result.append((type, (o + header)..<(o + size)))
            o += size
        }
        return result
    }

    static func read(_ file: RandomAccessFile, into md: inout ExtractedMetadata) {
        let top = atoms(file, from: 0, to: file.size)
        guard let moov = top.first(where: { $0.type == "moov" }) else { return }
        // moov holds sample tables and the cover: a few MB at most, read in one go.
        let b = file.read(at: moov.dataStart, count: moov.end - moov.dataStart)
        let children = atoms(in: b, from: 0, to: b.count)
        let mdatBytes = top.filter { $0.type == "mdat" }.reduce(0) { $0 + ($1.end - $1.dataStart) }

        if let mvhd = children.first(where: { $0.type == "mvhd" }) {
            let o = mvhd.data.lowerBound
            let version = o < b.count ? b[o] : 0
            let timescale = version == 1 ? Bytes.be32(b, o + 20) : Bytes.be32(b, o + 12)
            let duration = version == 1 ? Bytes.be64(b, o + 24) : Bytes.be32(b, o + 16)
            if timescale > 0 { md.durationMs = Int((Double(duration) / Double(timescale) * 1000).rounded()) }
        }
        for trak in children where trak.type == "trak" {
            guard let mdia = atoms(in: b, from: trak.data.lowerBound, to: trak.data.upperBound).first(where: { $0.type == "mdia" }) else { continue }
            let mdiaChildren = atoms(in: b, from: mdia.data.lowerBound, to: mdia.data.upperBound)
            guard let hdlr = mdiaChildren.first(where: { $0.type == "hdlr" }), Bytes.fourCC(b, hdlr.data.lowerBound + 8) == "soun",
                  let minf = mdiaChildren.first(where: { $0.type == "minf" }),
                  let stbl = atoms(in: b, from: minf.data.lowerBound, to: minf.data.upperBound).first(where: { $0.type == "stbl" }),
                  let stsd = atoms(in: b, from: stbl.data.lowerBound, to: stbl.data.upperBound).first(where: { $0.type == "stsd" }) else { continue }
            let entry = stsd.data.lowerBound + 8
            let format = Bytes.fourCC(b, entry + 4)
            let rate = Bytes.be32(b, entry + 32) >> 16
            if rate > 0 { md.sampleRate = rate }
            if format == "alac" || format == "fLaC" || format == "lpcm" { md.isLossless = true }
            break
        }
        if md.durationMs > 0, mdatBytes > 0 {
            md.bitrate = Int((Double(mdatBytes) * 8 / Double(md.durationMs)).rounded())
        }
        guard let udta = children.first(where: { $0.type == "udta" }),
              let meta = atoms(in: b, from: udta.data.lowerBound, to: udta.data.upperBound).first(where: { $0.type == "meta" }) else { return }
        // meta is a full box: 4 bytes of version and flags before its children.
        guard let ilst = atoms(in: b, from: meta.data.lowerBound + 4, to: meta.data.upperBound).first(where: { $0.type == "ilst" }) else { return }
        for item in atoms(in: b, from: ilst.data.lowerBound, to: ilst.data.upperBound) {
            let parts = atoms(in: b, from: item.data.lowerBound, to: item.data.upperBound)
            guard let data = parts.first(where: { $0.type == "data" }), data.data.count >= 8 else { continue }
            let kind = Bytes.be32(b, data.data.lowerBound) & 0xFFFFFF
            let payload = Array(b[(data.data.lowerBound + 8)..<data.data.upperBound])
            let string = String(decoding: payload, as: UTF8.self)
            func int() -> Int {
                var v = 0
                for byte in payload.prefix(8) { v = v << 8 | Int(byte) }
                return v
            }
            switch item.type {
            case "\u{A9}nam": if md.title == nil { md.title = string }
            case "\u{A9}ART": if md.artist == nil { md.artist = string }
            case "\u{A9}alb": if md.album == nil { md.album = string }
            case "aART": if md.albumArtist == nil { md.albumArtist = string }
            case "\u{A9}gen": if md.genre == nil { md.genre = string }
            case "gnre": if md.genre == nil, payload.count >= 2 { md.genre = ID3Genres.name(forIndex: Bytes.be16(payload, 0) - 1) }
            case "\u{A9}wrt": if md.composer == nil { md.composer = string }
            case "\u{A9}cmt": if md.comment == nil { md.comment = string }
            case "\u{A9}grp", "grup": if md.grouping == nil { md.grouping = string }
            case "\u{A9}day":
                if md.year == 0, let y = Int(string.prefix(4)) { md.year = y }
                if md.releaseDate == nil { md.releaseDate = DateParsing.parseISO(string) }
            case "trkn": if payload.count >= 6 { md.trackNumber = Bytes.be16(payload, 2); md.trackCount = Bytes.be16(payload, 4) }
            case "disk": if payload.count >= 6 { md.discNumber = Bytes.be16(payload, 2); md.discCount = Bytes.be16(payload, 4) }
            case "tmpo": md.bpm = int()
            case "cpil": md.compilation = int() != 0
            case "pcst": md.isPodcast = int() != 0
            case "\u{A9}lyr": if LyricsText.isReal(string) { md.hasLyrics = true }
            case "covr":
                for dataPart in parts where dataPart.type == "data" && dataPart.data.count >= 8 {
                    let imgKind = Bytes.be32(b, dataPart.data.lowerBound) & 0xFFFFFF
                    let imgBytes = Array(b[(dataPart.data.lowerBound + 8)..<dataPart.data.upperBound])
                    guard !imgBytes.isEmpty, imgKind == 13 || imgKind == 14 || imgKind == 0 || imgKind == 27 else { continue }
                    let imgData = Data(imgBytes)
                    if md.artworkData == nil {
                        md.artworkData = imgData
                    } else if md.collectAdditionalArtworks {
                        md.additionalArtworks.append(imgData)
                    }
                }
            case "----":
                if let nameBox = parts.first(where: { $0.type == "name" }), nameBox.data.count >= 4 {
                    let nameStr = String(decoding: b[(nameBox.data.lowerBound + 4)..<nameBox.data.upperBound], as: UTF8.self)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if nameStr.caseInsensitiveCompare(MusicSection.tagKey) == .orderedSame, md.section == nil {
                        md.section = MusicSection(tagValue: string)
                    }
                }
            default: break
            }
        }
    }
}

enum MP4Writer {
    static func write(
        url: URL,
        ext: String,
        track: LibraryTrack,
        customArtworkData: Data?,
        additionalArtworkData: [Data]?,
        isrc: String?,
        stripExistingNonTechnical: Bool
    ) async throws {
        let fm = FileManager.default
        let ffmpeg = try FFmpeg.requireBinary(for: "Writing audio tags")
        let workDir = url.deletingLastPathComponent()
        let token = UUID().uuidString
        let tempOutput = workDir.appendingPathComponent("\(url.deletingPathExtension().lastPathComponent).ippm-\(token).\(ext)")
        var tempArtworks: [URL] = []

        defer {
            if fm.fileExists(atPath: tempOutput.path) { try? fm.removeItem(at: tempOutput) }
            for art in tempArtworks where fm.fileExists(atPath: art.path) {
                try? fm.removeItem(at: art)
            }
        }

        var args: [String] = ["-y", "-v", "error", "-i", FileOps.nativePath(url)]

        let supportsAttachedPicture = ["m4a", "m4b", "mp4", "flac"].contains(ext)
        if supportsAttachedPicture, (customArtworkData != nil || additionalArtworkData != nil) {
            var allImages: [Data] = []
            if let primary = customArtworkData, !primary.isEmpty {
                allImages.append(primary)
            }
            if let additionalArtworkData {
                allImages.append(contentsOf: additionalArtworkData.filter { !$0.isEmpty })
            }
            if allImages.isEmpty {
                args += ["-map", "0:a", "-c:a", "copy"]
            } else {
                var codecFlags: [String] = ["-map", "0:a", "-c:a", "copy"]
                for (idx, artworkData) in allImages.enumerated() {
                    let isPNG = artworkData.starts(with: [0x89, 0x50, 0x4E, 0x47])
                    let isJPEG = artworkData.starts(with: [0xFF, 0xD8, 0xFF])
                    let artExt = isPNG ? "png" : "jpg"
                    let artURL = TemporaryMediaCache.shared.scratchURL(extension: artExt)
                    try artworkData.write(to: artURL, options: .atomic)
                    tempArtworks.append(artURL)

                    args += ["-i", FileOps.nativePath(artURL)]
                    codecFlags += ["-map", "\(idx + 1):v:0"]
                    codecFlags += ["-c:v:\(idx)", (isPNG || isJPEG) ? "copy" : "mjpeg"]
                    codecFlags += ["-disposition:v:\(idx)", "attached_pic"]
                }
                args += codecFlags
            }
        } else {
            args += ["-map", "0", "-c", "copy"]
        }

        var replayGainPairs: [(String, String)] = []
        if stripExistingNonTechnical {
            replayGainPairs = await extractReplayGainTags(ffmpeg: ffmpeg, url: url)
            args += ["-map_metadata", "-1"]
        } else {
            args += ["-map_metadata", "0"]
        }
        if ext == "m4a" || ext == "m4b" {
            args += ["-f", ext == "m4b" ? "ipod" : "mp4"]
        }

        // Read from the file itself: the library's hasLyrics may be stale, and real lyrics must survive.
        let fileTags = try? PortableTagReader.read(url)
        let fileHasLyrics = fileTags?.hasLyrics ?? true
        let resolvedSection = track.section ?? (stripExistingNonTechnical ? nil : fileTags?.section)
        for (key, value) in metadataPairs(for: track, fileExtension: ext, isrc: isrc, fileHasLyrics: fileHasLyrics, section: resolvedSection) {
            if stripExistingNonTechnical && value.isEmpty { continue }
            args += ["-metadata", "\(key)=\(value)"]
        }
        for (key, value) in replayGainPairs {
            args += ["-metadata", "\(key)=\(value)"]
        }

        args.append(FileOps.nativePath(tempOutput))
        try await FFmpeg.run(ffmpeg, args)

        let attrs = try? fm.attributesOfItem(atPath: tempOutput.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0 else {
            throw IPodDBError.io("FFmpeg produced an empty file for \(url.lastPathComponent)")
        }

        if ["m4a", "m4b", "mp4"].contains(ext) {
            try MP4FreeformTag.upsert(at: tempOutput, mean: "com.apple.iTunes", name: MusicSection.tagKey, value: resolvedSection?.tagValue)
        }

        try TagWriter.replaceFile(at: url, with: tempOutput)
    }

    private static func extractReplayGainTags(ffmpeg: String, url: URL) async -> [(String, String)] {
        final class LineBox: @unchecked Sendable {
            let lock = NSLock()
            var lines: [String] = []
            func append(_ s: String) {
                lock.lock(); lines.append(s); lock.unlock()
            }
        }
        let box = LineBox()
        try? await FFmpeg.run(ffmpeg, ["-v", "error", "-i", FileOps.nativePath(url), "-f", "ffmetadata", "pipe:1"]) { line in
            box.append(line)
        }
        var result: [(String, String)] = []
        for line in box.lines {
            guard let eq = line.firstIndex(of: "=") else { continue }
            let rawKey = String(line[..<eq]).trimmingCharacters(in: .whitespaces)
            let lower = rawKey.lowercased()
            guard lower.hasPrefix("replaygain_") || lower == "itunes_cddb_1" || lower == "soundcheck" else { continue }
            let val = String(line[line.index(after: eq)...])
            result.append((rawKey, val))
        }
        return result
    }

    /// `fileHasLyrics`: whether the file being rewritten holds real lyrics (read from the file).
    static func metadataPairs(for track: LibraryTrack, fileExtension ext: String, isrc: String? = nil, fileHasLyrics: Bool = true, section: MusicSection? = nil) -> [(String, String)] {
        var pairs: [(String, String)] = [
            ("title", track.title),
            ("artist", track.artist ?? ""),
            ("album", track.album ?? ""),
            ("album_artist", track.albumArtist ?? ""),
            ("composer", track.composer ?? ""),
            ("grouping", track.grouping ?? ""),
            ("genre", track.genre ?? ""),
            ("date", track.year > 0 ? "\(track.year)" : ""),
            ("track", TagText.fraction(track.trackNumber, total: track.trackCount)),
            ("disc", TagText.fraction(track.discNumber, total: track.discCount)),
            ("comment", track.comment ?? ""),
            ("compilation", track.compilation ? "1" : "0"),
        ]
        if let isrc, !isrc.isEmpty {
            pairs.append((ext == "flac" ? "ISRC" : "isrc", isrc))
        }

        let bpmValue = track.bpm > 0 ? "\(track.bpm)" : ""
        pairs.append((ext == "mp3" ? "TBPM" : "bpm", bpmValue))

        // An empty value removes the tag: typed lyrics replace the file's, and a file without real
        // lyrics loses any blank lyrics tag it carries.
        if track.customLyrics == true {
            let plain = track.lyrics.map(LyricsText.strippedPlainText)
            let clean = LyricsText.isReal(plain) ? plain! : ""
            pairs.append((ext == "mp3" ? "lyrics-eng" : "lyrics", clean))
        } else if !fileHasLyrics {
            pairs.append((ext == "mp3" ? "lyrics-eng" : "lyrics", ""))
        }

        if let sortTitle = track.sortTitle { pairs.append(("title-sort", sortTitle)) }
        if let sortAlbum = track.sortAlbum { pairs.append(("album-sort", sortAlbum)) }
        if let sortArtist = track.sortArtist { pairs.append(("artist-sort", sortArtist)) }
        if let sortAlbumArtist = track.sortAlbumArtist { pairs.append(("album_artist-sort", sortAlbumArtist)) }
        if let sortComposer = track.sortComposer { pairs.append(("composer-sort", sortComposer)) }
        if !["m4a", "m4b", "mp4"].contains(ext), let resolvedSection = section ?? track.section {
            pairs.append((MusicSection.tagKey, resolvedSection.tagValue))
        }

        return pairs
    }
}
