import Foundation
import iPodKit
import LibraryKit
import MediaKit

/// Applies one approved proposal to its audio file, local artwork and lyrics storage.
enum MetadataFileApplier {
    typealias Outcome = (track: LibraryTrack?, error: String?, lyricsWritten: Bool, lrcWritten: Bool)

    static func apply(
        _ prop: BatchMetadataCoordinator.TrackProposal,
        artwork artData: Data?,
        artworkStore: ArtworkStore?,
        hostFolder: URL?
    ) async -> Outcome {
        var updated = prop.track
        for change in prop.changes where change.isAccepted {
            switch change.field {
            case .title: updated.title = change.proposedValue
            case .artist: updated.artist = change.proposedValue
            case .album: updated.album = change.proposedValue
            case .albumArtist: updated.albumArtist = change.proposedValue
            case .genre: updated.genre = change.proposedValue
            case .composer: updated.composer = change.proposedValue
            case .year: if let v = Int(change.proposedValue) { updated.year = v }
            case .trackNumber: if let v = Int(change.proposedValue) { updated.trackNumber = v }
            case .trackCount: if let v = Int(change.proposedValue) { updated.trackCount = v }
            case .discNumber: if let v = Int(change.proposedValue) { updated.discNumber = v }
            case .discCount: if let v = Int(change.proposedValue) { updated.discCount = v }
            }
        }

        var lyricsWritten = false
        var syncedLyrics: String?
        if prop.applyLyrics {
            switch prop.lyricsOutcome {
            case .matched(let plainText, let syncedLRC, _):
                updated.lyrics = plainText
                updated.customLyrics = true
                updated.hasLyrics = LyricsText.isReal(plainText)
                lyricsWritten = updated.hasLyrics
                syncedLyrics = syncedLRC
            case .instrumental:
                updated.lyrics = nil
                updated.customLyrics = true
                updated.hasLyrics = false
            default:
                break
            }
        }

        if let artData, let artworkStore, let key = artworkStore.key(for: artData) {
            updated.artworkKey = key
        }

        do {
            try await TagWriter.writeTags(for: updated, customArtworkData: artData)
            let fileURL = URL(fileURLWithPath: updated.path)
            let attrs = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            if let size = attrs?.fileSize { updated.fileSize = Int64(size) }
            updated.dateModified = attrs?.contentModificationDate ?? Date()
            if updated.audioFingerprint == nil {
                updated.audioFingerprint = try? AudioFingerprint.read(fileURL)
            }
            updated.fileFingerprint = try? FileFingerprint.read(fileURL)
            var lrcWritten = false
            if let syncedLyrics, let hostFolder {
                let fingerprint = updated.audioFingerprint ?? updated.fileFingerprint ?? updated.id.uuidString
                lrcWritten = (try? LyricsStorage.writeLRC(syncedLyrics, fingerprint: fingerprint, hostFolder: hostFolder)) != nil
            }
            return (updated, nil, lyricsWritten, lrcWritten)
        } catch {
            return (nil, "\(prop.track.title): \(error.localizedDescription)", false, false)
        }
    }
}
