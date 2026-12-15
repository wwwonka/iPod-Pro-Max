import Foundation
import LibraryKit
import PluginKit

/// Pure decisions used to construct review proposals from ranked candidates.
enum MetadataMatching {
    typealias TrackField = BatchMetadataCoordinator.TrackField
    typealias FieldChange = BatchMetadataCoordinator.FieldChange

    static func choose(track: LibraryTrack, matches: [MetadataMatch], albumMatch: MetadataMatch?) -> MetadataMatch? {
        return matches.first ?? albumMatch.map { base in
            MetadataMatch(
                id: base.id,
                source: base.source,
                score: base.score,
                title: track.title,
                artist: base.artist,
                album: base.album,
                albumArtist: base.albumArtist,
                year: base.year,
                trackNumber: track.trackNumber > 0 ? track.trackNumber : nil,
                trackCount: base.trackCount,
                discNumber: base.discNumber,
                discCount: base.discCount,
                genre: base.genre,
                musicBrainzReleaseID: base.musicBrainzReleaseID,
                artworkURL: base.artworkURL
            )
        }
    }

    /// Builds `FieldChange` items comparing existing `LibraryTrack` fields against `MetadataMatch`.
    /// Empty fields default to accepted; non-empty differing fields are flagged as conflicts (unchecked).
    /// `MusicSection` is intentionally NEVER guessed or modified.
    static func diffFields(track: LibraryTrack, match: MetadataMatch) -> [FieldChange] {
        var out: [FieldChange] = []

        func compareString(_ field: TrackField, current: String?, proposed: String?, treatPlaceholderTitle: Bool = false) {
            guard let prop = proposed?.trimmingCharacters(in: .whitespacesAndNewlines), !prop.isEmpty else { return }
            let curTrim = current?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let isEmpty: Bool
            if treatPlaceholderTitle {
                let stem = URL(fileURLWithPath: track.path).deletingPathExtension().lastPathComponent
                isEmpty = curTrim.isEmpty || (curTrim == stem && track.artist == nil && track.album == nil)
            } else {
                isEmpty = curTrim.isEmpty
            }
            if isEmpty {
                out.append(FieldChange(trackID: track.id, field: field, currentValue: nil, proposedValue: prop, isAccepted: true))
            } else if curTrim.caseInsensitiveCompare("Unknown Album") == .orderedSame
                        || curTrim.caseInsensitiveCompare("Unknown Artist") == .orderedSame {
                out.append(FieldChange(trackID: track.id, field: field, currentValue: nil, proposedValue: prop, isAccepted: true))
            } else if curTrim.caseInsensitiveCompare(prop) != .orderedSame {
                out.append(FieldChange(trackID: track.id, field: field, currentValue: curTrim, proposedValue: prop, isAccepted: false))
            }
        }

        func compareInt(_ field: TrackField, current: Int, proposed: Int?) {
            guard let prop = proposed, prop > 0 else { return }
            if current <= 0 {
                out.append(FieldChange(trackID: track.id, field: field, currentValue: nil, proposedValue: "\(prop)", isAccepted: true))
            } else if current != prop {
                out.append(FieldChange(trackID: track.id, field: field, currentValue: "\(current)", proposedValue: "\(prop)", isAccepted: false))
            }
        }

        compareString(.title, current: track.title, proposed: match.title, treatPlaceholderTitle: true)
        compareString(.artist, current: track.artist, proposed: match.artist)
        compareString(.album, current: track.album, proposed: match.album)
        compareString(.albumArtist, current: track.albumArtist, proposed: match.albumArtist)
        compareString(.genre, current: track.genre, proposed: match.genre)
        compareInt(.year, current: track.year, proposed: match.year)
        compareInt(.trackNumber, current: track.trackNumber, proposed: match.trackNumber)
        compareInt(.trackCount, current: track.trackCount, proposed: match.trackCount)
        compareInt(.discNumber, current: track.discNumber, proposed: match.discNumber)
        compareInt(.discCount, current: track.discCount, proposed: match.discCount)
        return out
    }
}
