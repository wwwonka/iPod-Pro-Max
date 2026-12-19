import Foundation
import LibraryKit
import MediaKit

/// One book of the audiobooks folder: a subfolder with its chapters, or a loose file.
public struct AudiobookEntry: Identifiable {
    public var id: String
    public var title: String
    public var author: String
    public var chapters: [LibraryTrack]

    /// The books of `tracks`, by title. Computed off the main thread when the library loads.
    public static func books(from tracks: [LibraryTrack]) -> [AudiobookEntry] {
        AudiobookScanner.bookGroups(tracks).map { chapters in
            let first = chapters[0]
            return AudiobookEntry(id: first.id.uuidString, title: first.album ?? first.title, author: first.artist ?? "Unknown Author", chapters: chapters)
        }
        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// The chapters of every book as rows of the track table (which gives them selection and the
    /// platform's drag onto an iPod): book by book, in reading order. A chapter's id is its track id.
    public static func rows(_ books: [AudiobookEntry]) -> [TrackRow] {
        books.flatMap { book in
            book.chapters.map { chapter in
                TrackRow(id: chapter.id.uuidString, title: chapter.title, artist: book.author, album: book.title,
                         number: chapter.trackNumber > 0 ? "\(chapter.trackNumber)" : "", year: "",
                         duration: duration(chapter.durationMs), path: chapter.path,
                         lyrics: chapter.lyrics,
                         playbackSubtitle: book.title + (chapter.trackNumber > 0 ? " — Chapter \(chapter.trackNumber)" : ""),
                         playbackKind: .audiobook, artworkKey: chapter.artworkKey,
                         albumArtist: chapter.albumArtist ?? "", genre: chapter.genre ?? "", composer: chapter.composer ?? "",
                         discNumber: chapter.discNumber, rating: chapter.rating,
                         comment: chapter.comment ?? "", grouping: chapter.grouping ?? "",
                         bpm: chapter.bpm, bitrate: chapter.bitrate, fileSize: chapter.fileSize,
                         fileExtension: chapter.fileExtension, isLossless: chapter.isLossless,
                         dateModified: chapter.dateModified)
            }
        }
    }

    private static func duration(_ ms: Int) -> String {
        let s = ms / 1000
        let two = { (n: Int) in n < 10 ? "0\(n)" : "\(n)" }
        return s >= 3600 ? "\(s / 3600):\(two(s % 3600 / 60)):\(two(s % 60))" : "\(s / 60):\(two(s % 60))"
    }

    public init(id: String, title: String, author: String, chapters: [LibraryTrack]) {
        self.id = id
        self.title = title
        self.author = author
        self.chapters = chapters
    }
}
