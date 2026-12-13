#if canImport(AppKitBackend)
import AppKit
import AppLogic
import Foundation
import iPodKit
import MediaKit

struct LibraryAutocompleteValues {
    var titles: [String] = []
    var artists: [String] = []
    var albums: [String] = []
    var albumArtists: [String] = []
    var composers: [String] = []
    var groupings: [String] = []
    var genres: [String] = []
}

/// Coordinates opening and saving from the macOS Metadata Editor window (`MUS-21` → `MUS-32`).
@MainActor
final class MetadataEditorController {
    static let shared = MetadataEditorController()

    typealias TrackLookup = @MainActor (UUID) -> LibraryTrack?
    typealias GenreProvider = @MainActor () -> [String]
    typealias SuggestionsProvider = @MainActor () -> LibraryAutocompleteValues
    typealias SaveHandler = @MainActor (
        _ tracks: [LibraryTrack],
        _ customArtworkData: Data?,
        _ additionalArtworkData: [Data]?,
        _ perTrackArtworkData: [UUID: Data]?,
        _ completion: @escaping @MainActor (Result<Void, Error>) -> Void
    ) -> Void

    private var trackLookup: TrackLookup?
    private var genreProvider: GenreProvider?
    private var suggestionsProvider: SuggestionsProvider?
    private var artworkFolder: URL?
    private var onSaveTracks: SaveHandler?
    private var windowController: MetadataEditorWindowController?

    private init() {}

    func configure(
        artworkFolder: URL?,
        trackLookup: @escaping TrackLookup,
        genreProvider: @escaping GenreProvider,
        suggestionsProvider: SuggestionsProvider? = nil,
        onSaveTracks: @escaping SaveHandler
    ) {
        self.artworkFolder = artworkFolder
        self.trackLookup = trackLookup
        self.genreProvider = genreProvider
        self.suggestionsProvider = suggestionsProvider
        self.onSaveTracks = onSaveTracks
    }

    /// Saves a new cover on these songs without opening the editor (a picture dropped on an album).
    func setArtwork(_ data: Data, for rows: [TrackRow]) {
        guard let trackLookup, let onSaveTracks else { return }
        let tracks = rows.compactMap { UUID(uuidString: $0.id).flatMap(trackLookup) }
        guard !tracks.isEmpty else { return }
        onSaveTracks(tracks, data, nil, nil) { result in
            if case .failure(let error) = result { NSLog("[imagedrop] cover not saved: %@", String(describing: error)) }
        }
    }

    func open(rows: [TrackRow], index: Int) {
        open(rows: rows, indices: [index])
    }

    func open(rows: [TrackRow], indices: [Int]) {
        let valid = indices.filter { rows.indices.contains($0) }
        guard !valid.isEmpty else { return }
        if windowController == nil {
            windowController = MetadataEditorWindowController()
        }
        windowController?.configure(
            rows: rows,
            indices: valid,
            artworkFolder: artworkFolder,
            trackLookup: trackLookup,
            genreProvider: genreProvider,
            suggestionsProvider: suggestionsProvider,
            onSaveTracks: onSaveTracks
        )
        windowController?.presentWindow()
    }
}
#endif
