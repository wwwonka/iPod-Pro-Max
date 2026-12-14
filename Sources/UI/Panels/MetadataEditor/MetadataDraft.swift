#if canImport(AppKitBackend)
import AppKit
import Foundation
import iPodKit
import LibraryKit

// MARK: - Draft Model

struct ArtworkSlot {
    var data: Data?
    var image: NSImage
}

struct MetadataDraft {
    var track: LibraryTrack
    var artworks: [ArtworkSlot] = []
    var selectedArtworkIndex: Int = 0
    var artworksModified: Bool = false
    var resetPlayCount: Bool = false

    var customArtworkData: Data? {
        get { artworks.first?.data }
        set {
            if let data = newValue {
                if data.isEmpty {
                    artworks = []
                    selectedArtworkIndex = 0
                } else if artworks.isEmpty {
                    let img = customArtworkImage ?? NSImage(data: data) ?? NSImage()
                    artworks = [ArtworkSlot(data: data, image: img)]
                    selectedArtworkIndex = 0
                } else {
                    artworks[0].data = data
                }
            } else if !artworks.isEmpty {
                artworks[0].data = nil
            }
        }
    }

    var customArtworkImage: NSImage? {
        get { artworks.first?.image }
        set {
            if let img = newValue {
                if artworks.isEmpty {
                    artworks = [ArtworkSlot(data: nil, image: img)]
                    selectedArtworkIndex = 0
                } else {
                    artworks[0].image = img
                }
            } else if !artworks.isEmpty {
                artworks.remove(at: 0)
                selectedArtworkIndex = min(selectedArtworkIndex, max(0, artworks.count - 1))
            }
        }
    }

    // Options helpers
    var hasStartTime: Bool
    var startTimeMs: Int
    var hasStopTime: Bool
    var stopTimeMs: Int

    init(track: LibraryTrack, artworkImage: NSImage?) {
        self.track = track
        if let artworkImage {
            self.artworks = [ArtworkSlot(data: nil, image: artworkImage)]
        }
        self.hasStartTime = track.startTimeMs != nil
        self.startTimeMs = track.startTimeMs ?? 0
        self.hasStopTime = track.stopTimeMs != nil
        self.stopTimeMs = track.stopTimeMs ?? max(0, track.durationMs)
    }

    init(track: LibraryTrack, artworks: [ArtworkSlot]) {
        self.track = track
        self.artworks = artworks
        self.hasStartTime = track.startTimeMs != nil
        self.startTimeMs = track.startTimeMs ?? 0
        self.hasStopTime = track.stopTimeMs != nil
        self.stopTimeMs = track.stopTimeMs ?? max(0, track.durationMs)
    }

    func finalizedTrack() -> LibraryTrack {
        var t = track
        if resetPlayCount {
            t.playCount = 0
            t.lastPlayed = nil
        }
        t.startTimeMs = hasStartTime ? max(0, min(startTimeMs, max(0, t.durationMs))) : nil
        if hasStopTime {
            let minStop = t.startTimeMs ?? 0
            let maxStop = max(minStop, t.durationMs)
            t.stopTimeMs = max(minStop, min(stopTimeMs, maxStop))
        } else {
            t.stopTimeMs = nil
        }
        // Typed lyrics decide; otherwise the file keeps the lyrics it has (or doesn't).
        if t.customLyrics == true { t.hasLyrics = LyricsText.isReal(t.lyrics) }
        t.dateModified = Date()
        return t
    }
}
#endif
