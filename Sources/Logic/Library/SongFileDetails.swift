import Foundation
import LibraryKit
import MediaKit

/// What the editor's File page says about a song's file: what the library knows first, then what
/// the file itself tells. Empty when unknown.
public struct SongFileDetails: Equatable, Sendable {
    public private(set) var kind: String
    public private(set) var duration: String
    public private(set) var size: String
    public private(set) var bitRate: String
    public private(set) var sampleRate: String
    public private(set) var volume: String
    public private(set) var added: String
    public private(set) var modified: String
    public private(set) var channels = ""
    public private(set) var format = ""
    public private(set) var id3 = ""
    public private(set) var encoder = ""

    public init(_ song: LibraryTrack) {
        kind = AudioFileDetails.kind(of: song.fileExtension)
        duration = SongTime.text(song.durationMs)
        size = song.fileSize > 0 ? Self.size(song.fileSize) : ""
        bitRate = song.bitrate > 0 ? "\(song.bitrate) kbps" : ""
        sampleRate = song.sampleRate > 0 ? String(format: "%.3f kHz", Double(song.sampleRate) / 1000) : ""
        volume = song.volumeAdjustment.map { $0 == 0 ? "" : Self.percent($0) } ?? ""
        added = Self.text(song.dateAdded)
        modified = song.dateModified.map(Self.text) ?? ""
    }

    /// Reads the file, which takes a moment.
    public func reading(_ path: String) async -> Self {
        let file = await Task.detached(priority: .utility) { await AudioFileDetails.read(URL(fileURLWithPath: path)) }.value
        var details = self
        switch file.channels {
        case 1?: details.channels = "Mono"
        case 2?: details.channels = "Stereo"
        case let count? where count > 2: details.channels = "\(count) channels"
        default: break
        }
        details.format = file.format ?? ""
        details.id3 = file.id3Version.map { "v2.\($0)" } ?? ""
        details.encoder = file.encoder ?? ""
        if let date = file.modified { details.modified = Self.text(date) }
        if let size = file.size, size > 0 { details.size = Self.size(size) }
        return details
    }

    static func percent(_ volume: Int) -> String { "\(volume > 0 ? "+" : "")\(volume)%" }
    static func text(_ date: Date) -> String { DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .short) }
    private static func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
}

/// A moment in a song, as the editor writes it: `3:05`, or `3:05.250`.
enum SongTime {
    static func text(_ milliseconds: Int, thousandths: Bool = false) -> String {
        let time = max(0, milliseconds)
        let text = String(format: "%d:%02d", time / 60_000, time / 1000 % 60)
        return thousandths ? text + String(format: ".%03d", time % 1000) : text
    }

    static func milliseconds(_ text: String) -> Int? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = text.split(separator: ":")
        if parts.count == 2, let minutes = Int(parts[0]), let seconds = Double(parts[1]) {
            return max(0, Int((Double(minutes * 60) + seconds) * 1000))
        }
        return Double(text).map { max(0, Int($0 * 1000)) }
    }
}
