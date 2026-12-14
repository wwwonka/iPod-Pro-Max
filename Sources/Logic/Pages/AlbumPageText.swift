import Foundation

/// The words of an album or playlist page, including the linked part of a service's credit.
public struct AlbumPageText {
    public let details: String
    public let notes: String
    public let footer: String
    public let artist: String
    /// Offset in the credit alone; the renderer adds its service logo and space.
    public let ownerRange: NSRange?

    public init(_ album: AlbumInfo) {
        details = [album.genre, album.year].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        notes = album.notes ?? ""
        let songs = songCount(album.rows.count)
        footer = formattedAlbumDuration(durationMs: album.durationMs, fullUnits: true)
            .map { "\(songs), \($0)".uppercased() } ?? songs.uppercased()
        if album.sourcePluginID != nil, let owner = album.ownerName, !owner.isEmpty {
            let prefix = album.artist + " by "
            artist = prefix + owner
            ownerRange = NSRange(location: prefix.utf16.count, length: owner.utf16.count)
        } else {
            artist = album.artist
            ownerRange = nil
        }
    }

    public static let play = "Play"
    public static let shuffle = "Shuffle"
    public static let more = "More"
    public static let back = "Back"
    public static let edit = "Edit Playlist"
    public static func refresh(_ refreshing: Bool) -> String { refreshing ? "Stop Refresh" : "Refresh Playlist" }
    public static func download(_ phase: DownloadPhase?) -> String? { phase == .offered ? "Download All" : phase?.help }
}
