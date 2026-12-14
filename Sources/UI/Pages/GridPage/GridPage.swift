import AppLogic
import Foundation
import SwiftCrossUI
import MacTheme
import LibraryKit

/// What a click on a grid item does.
enum GridAction {
    /// Albums: a click opens the item's Album page; they can be played.
    case expand(onSelect: (String) -> Void, onPlay: (TrackRow, [TrackRow]) -> Void)
    /// Games: a click selects, a double-click opens the item.
    case open((String) -> Void)
}

/// The cover grid of a section with everything every grid page shares: the pinch zoom and its
/// saving per section, Cmd-A and drag (in `AlbumBrowser`). The page around it draws the background.
struct GridPage: View {
    var section: GridSection
    var items: [AlbumInfo]
    var artworkFolder: URL?
    var query: String
    var artworkSizes: [String: Double]
    var store: PortableLibraryStore?
    var action: GridAction
    var onToggleFavorite: (([String], Bool) -> Void)? = nil
    /// Keeps the app's copy of the sizes current once a pinch ends.
    var onArtworkSizesChange: ([String: Double]) -> Void

    var body: some View {
        browser
    }

    private var browser: AlbumBrowser {
        let key = section.key
        let commit: (Double) -> Void = { size in
            var sizes = artworkSizes; sizes[key] = size
            onArtworkSizesChange(sizes)
        }
        let onSelect: (String) -> Void, onPlay: (TrackRow, [TrackRow]) -> Void, onOpen: ((String) -> Void)?
        switch action {
        case .expand(let select, let play): onSelect = select; onPlay = play; onOpen = nil
        case .open(let open): onSelect = { _ in }; onPlay = { _, _ in }; onOpen = open
        }
        var result = AlbumBrowser(albums: items, artworkFolder: artworkFolder, query: query, onSelect: onSelect,
                            artworkSize: section.artworkSize(in: artworkSizes),
                            onArtworkSize: { size in
                                // AppKit resizes live during the pinch and reports the end in `onArtworkCommit`;
                                // the other backends only report through this one.
                                #if !canImport(AppKitBackend)
                                commit(size)
                                #endif
                                if let store { PortablePreferences.shared.change(in: store) { $0.gridArtworkSizes[key] = size } }
                            },
                            onArtworkCommit: commit, onPlay: onPlay,
                            artworkAspect: section.artworkAspect, onOpen: onOpen)
        #if canImport(AppKitBackend)
        result.onToggleFavorite = onToggleFavorite
        #endif
        return result
    }
}
