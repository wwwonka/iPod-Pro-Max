import AppLogic
import Foundation
import SwiftCrossUI
import MacTheme
import LibraryKit

/// What a click on a grid item does.
enum GridAction {
    /// Music covers can be opened or played.
    case expand(onSelect: (String) -> Void, onPlay: (TrackRow, [TrackRow]) -> Void)
    /// Games: a click selects, a double-click opens the item.
    case open((String) -> Void)
}

/// The cover grid of a section with everything every grid page shares: the pinch zoom and its
/// saving per section, Cmd-A and drag (in `AlbumBrowser`). The page around it draws the background.
struct GridPage: View {
    var section: PageLayout.GridKind
    var items: [AlbumInfo]
    var artworkFolder: URL?
    var query: String
    var artworkSizes: [String: Double]
    var store: PortableLibraryStore?
    var action: GridAction
    var onToggleFavorite: (([String], Bool) -> Void)? = nil
    var browserOptions = AlbumBrowserOptions()
    var onBrowserOptionsChange: (AlbumBrowserOptions) -> Void = { _ in }
    var sectionControls: SectionControls? = nil
    /// Drawn by the Mac grid under its bar; other backends draw theirs over the grid.
    var emptyCover: EmptyStateContent? = nil
    var makeAlbumDetail: @MainActor () -> AlbumDetail = { AlbumDetail() }
    var pageAlbums: [AlbumInfo]? = nil
    /// Distinguishes retained playlist grids (the root and each folder) for their local transition.
    var contentIdentity: String? = nil
    var backInNavigationBar = false
    /// The grid is itself a second page (a folder): its bar shows the Back chevron.
    var onGridBack: (() -> Void)? = nil
    var albumDetailID: String? = nil
    var onOpenAlbum: (String?) -> Void = { _ in }
    var onCloseDetail: () -> Void = {}
    var registerBackInterceptor: ((@escaping () -> Bool) -> Void)? = nil
    #if canImport(AppKitBackend)
    /// The playlist opened from one of the tiles, shown over the grid.
    var playlistPage: PlaylistPage? = nil
    func showing(_ playlist: PlaylistPage?) -> GridPage {
        var page = self
        page.playlistPage = playlist
        return page
    }
    #endif
    /// Keeps the app's copy of the sizes current once a pinch ends.
    var onArtworkSizesChange: ([String: Double]) -> Void

    var body: some View {
        browser
    }

    private var style: GridSection {
        switch section {
        case .albums: .albums
        case .playlists: .playlists
        case .games: .games
        }
    }

    private var browser: AlbumBrowser {
        let key = style.key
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
                            artworkSize: style.artworkSize(in: artworkSizes),
                            onArtworkSize: { size in
                                // AppKit resizes live during the pinch and reports the end in `onArtworkCommit`;
                                // the other backends only report through this one.
                                #if !canImport(AppKitBackend)
                                commit(size)
                                #endif
                                if let store { PortablePreferences.shared.change(in: store) { $0.gridArtworkSizes[key] = size } }
                            },
                            onArtworkCommit: commit, onPlay: onPlay,
                            artworkAspect: style.artworkAspect, onOpen: onOpen)
        #if canImport(AppKitBackend)
        result.kind = section
        result.onToggleFavorite = onToggleFavorite
        result.browserOptions = browserOptions
        result.onBrowserOptionsChange = onBrowserOptionsChange
        result.sectionControls = sectionControls
        result.emptyCover = emptyCover
        result.makeAlbumDetail = makeAlbumDetail
        result.pageAlbums = pageAlbums
        result.contentIdentity = contentIdentity
        result.playlistPage = playlistPage
        result.backInNavigationBar = backInNavigationBar
        result.onGridBack = onGridBack
        result.albumDetailID = albumDetailID
        result.onOpenAlbum = onOpenAlbum
        result.onCloseDetail = onCloseDetail
        result.registerBackInterceptor = registerBackInterceptor
        #endif
        return result
    }
}
