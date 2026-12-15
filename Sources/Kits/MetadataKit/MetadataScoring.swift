import Foundation
import PluginKit

/// Local scoring rules for candidate matches supplied by metadata providers.
enum MetadataScoring {
    static func ranked(_ candidates: [MetadataMatch]) -> [MetadataMatch] {
        candidates.sorted { $0.score > $1.score }
    }

    static func musicBrainz(providerScore: Int?, title: String, query: MetadataQuery) -> Double {
        let wantedTitle = query.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var score = min(0.84, Double(providerScore ?? 80) / 100.0)
        let recLower = title.lowercased()
        if !wantedTitle.isEmpty, recLower != wantedTitle,
           recLower.contains("edit") || recLower.contains("remix") || recLower.contains("karaoke"),
           !wantedTitle.contains("edit") && !wantedTitle.contains("remix") && !wantedTitle.contains("karaoke") {
            score -= 0.25
        }
        return score
    }

    struct ITunesQuery {
        private let wantedTitle: String
        private let wantedArtist: String
        private let wantedAlbum: String
        private let queryLower: String
        private let durationMs: Int?
        private let isAlbumSearch: Bool

        init(query: MetadataQuery, isAlbumSearch: Bool) {
            wantedTitle = Self.norm(query.title)
            wantedArtist = Self.norm(query.artist ?? "")
            wantedAlbum = Self.norm(query.album ?? "")
            queryLower = query.title.lowercased()
            durationMs = query.durationMs
            self.isAlbumSearch = isAlbumSearch
        }

        func score(title: String, artist: String?, album: String, durationMs: Int?) -> Double {
            var score = 0.72
            let gotTitle = Self.norm(title)
            let gotArtist = Self.norm(artist ?? "")
            let gotAlbum = Self.norm(album)

            if !wantedTitle.isEmpty {
                if gotTitle == wantedTitle { score += 0.16 }
                else if gotTitle.contains(wantedTitle) || wantedTitle.contains(gotTitle) { score += 0.09 }
            } else if isAlbumSearch {
                score += 0.12
            }

            if !wantedArtist.isEmpty {
                if gotArtist == wantedArtist { score += 0.11 }
                else if gotArtist.contains(wantedArtist) || wantedArtist.contains(gotArtist) { score += 0.06 }
            }

            if !wantedAlbum.isEmpty && !gotAlbum.isEmpty {
                if gotAlbum == wantedAlbum { score += 0.03 }
                else if gotAlbum.contains(wantedAlbum) { score += 0.01 }
            }

            if let dur = self.durationMs, dur > 0, let ms = durationMs, abs(ms - dur) <= 5_000 {
                score += 0.02
            }

            let rawLower = title.lowercased()
            for noise in ["karaoke", "tribute", "instrumental", "remix", "live", "radio edit"] {
                if rawLower.contains(noise) && !queryLower.contains(noise) {
                    score -= 0.25
                    break
                }
            }
            return min(0.99, max(0.30, score))
        }

        private static func norm(_ s: String) -> String {
            s.trimmingCharacters(in: .whitespacesAndNewlines)
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        }
    }

}
