import Foundation
import LibraryKit

public enum PortableTagReader {
    public static func read(_ url: URL) throws -> ExtractedMetadata {
        try read(url, collectAdditionalArtworks: false)
    }

    public static func readArtworks(_ url: URL) -> [Data] {
        guard let md = try? read(url, collectAdditionalArtworks: true) else { return [] }
        var out: [Data] = []
        if let primary = md.artworkData, !primary.isEmpty { out.append(primary) }
        out.append(contentsOf: md.additionalArtworks.filter { !$0.isEmpty })
        return out
    }

    private static func read(_ url: URL, collectAdditionalArtworks: Bool) throws -> ExtractedMetadata {
        let file = try RandomAccessFile(url: url)
        defer { file.close() }
        var md = ExtractedMetadata()
        md.collectAdditionalArtworks = collectAdditionalArtworks
        let head = file.read(at: 0, count: 12)
        let ext = url.pathExtension.lowercased()

        if head.starts(with: Array("fLaC".utf8)) || (head.starts(with: Array("ID3".utf8)) && ext == "flac") {
            FLACReader.read(file, into: &md)
        } else if head.count >= 8, Array(head[4..<8]) == Array("ftyp".utf8) || ["m4a", "m4b", "m4p", "mp4", "m4v", "mov"].contains(ext) {
            MP4Reader.read(file, into: &md)
        } else if head.starts(with: Array("OggS".utf8)) {
            OggReader.read(file, into: &md)
        } else if head.starts(with: Array("RIFF".utf8)), head.count >= 12, Array(head[8..<12]) == Array("WAVE".utf8) {
            WAVReader.read(file, into: &md)
        } else if head.starts(with: Array("FORM".utf8)), head.count >= 12, ["AIFF", "AIFC"].contains(String(decoding: head[8..<12], as: UTF8.self)) {
            AIFFReader.read(file, into: &md)
        } else {
            MP3Reader.read(file, into: &md)
        }
        md.normalize()
        if md.bitrate == 0, md.durationMs > 0 {
            md.bitrate = Int((Double(file.size) * 8 / Double(md.durationMs)).rounded())
        }
        return md
    }
}

extension ExtractedMetadata {
    /// Same cleanup as the AVFoundation path: trimmed strings, empty values dropped, "(17)" genres named.
    mutating func normalize() {
        func clean(_ s: String?) -> String? {
            guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\0", with: ""), !t.isEmpty else { return nil }
            return t
        }
        title = clean(title); artist = clean(artist); album = clean(album); albumArtist = clean(albumArtist)
        composer = clean(composer); comment = clean(comment); grouping = clean(grouping)
        if let g = clean(genre) { genre = ID3Genres.normalize(g) } else { genre = nil }
    }
}
