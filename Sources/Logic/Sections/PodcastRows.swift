import Foundation
import LibraryKit

/// Podcast episodes as rows of the song table. The same array comes back while nothing visible
/// changed (download progress, for one, doesn't), so the table doesn't reload and lose its selection.
@MainActor
final class PodcastRows {
    private var showID: UUID?
    private var revision = -1
    private var rows: [TrackRow] = []

    /// The episodes of one show, in its order. `revision` grows when the episodes change.
    func rows(of show: PodcastShow?, revision: Int) -> [TrackRow] {
        guard let show else { showID = nil; self.revision = -1; rows = []; return rows }
        if showID == show.id, self.revision == revision { return rows }
        self.revision = revision
        let fresh = show.sortedEpisodes.map { Self.row($0, of: show) }
        if showID == show.id, fresh == rows { return rows }
        showID = show.id
        rows = fresh
        return rows
    }

    /// The episodes of every show, newest first.
    func latest(of shows: [PodcastShow], revision: Int) -> [TrackRow] {
        if showID == nil, self.revision == revision { return rows }
        self.revision = revision
        showID = nil
        rows = shows.flatMap { show in show.episodes.map { (show, $0) } }
            .sorted { ($0.1.publishedAt ?? .distantPast) > ($1.1.publishedAt ?? .distantPast) }
            .map { Self.row($1, of: $0) }
        return rows
    }

    private static func row(_ episode: PodcastEpisode, of show: PodcastShow) -> TrackRow {
        let date = episode.publishedAt
        return TrackRow(
            id: episode.id.uuidString,
            title: (episode.played ? "" : "● ") + episode.title + (episode.isDownloaded ? "" : "  (not downloaded)"),
            artist: show.author ?? show.title, album: show.title,
            number: (episode.episodeNumber ?? 0) > 0 ? "\(episode.episodeNumber!)" : "",
            year: date.map { String(Calendar(identifier: .gregorian).component(.year, from: $0)) } ?? "",
            duration: duration(episode.durationMs ?? 0), path: episode.localPath,
            playbackTitle: episode.title,
            playbackSubtitle: show.title + (date.map { " — " + DateFormatter.localizedString(from: $0, dateStyle: .medium, timeStyle: .none) } ?? ""),
            playbackKind: .podcast, artworkKey: show.artworkKey, dateAdded: date)
    }

    private static func duration(_ ms: Int) -> String {
        let s = ms / 1000
        let two = { (n: Int) in n < 10 ? "0\(n)" : "\(n)" }
        return s >= 3600 ? "\(s / 3600):\(two(s % 3600 / 60)):\(two(s % 60))" : "\(s / 60):\(two(s % 60))"
    }
}
