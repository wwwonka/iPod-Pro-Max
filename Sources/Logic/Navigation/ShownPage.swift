import Foundation
import LibraryKit

/// What the page shown contains, gathered from the controllers that know: its title, its songs, its
/// covers, and what replaces them when there is nothing. Asking again without a change is cheap.
@MainActor
public final class ShownPage {
    private let session: LibrarySession, navigation: AppNavigation, sources: LibrarySources
    private let podcasts: PodcastController, subscriptions: SubscriptionController, appearance: ListAppearance
    private let albumBrowser: AlbumBrowserPreferences?
    private let picked = ArtistSelectionCache(), episodes = PodcastRows(), searched = SearchCache()
    private var gridSearch = IncrementalSearch.albums
    private var playlistFilter = IncrementalSearch<AlbumInfo>(words: FastSearch.playlistKey)
    private var sortedTracks: (source: [TrackRow], revision: Int, options: CollectionOptions, rows: [TrackRow])?
    private var trackNarrowing = SectionNarrowing<[TrackRow]>()
    private var favoriteSource: [TrackRow] = []
    private var favoriteResult: [TrackRow] = []
    private var albumNarrowing = SectionNarrowing<[AlbumInfo]>()
    private var browseNarrowing = SectionNarrowing<BrowseIndex>()
    private(set) var songTotal = SongTotal()
    private var cachedRawAlbums: [AlbumInfo] = []
    private var cachedBrowserOptions: AlbumBrowserOptions?
    private var cachedArrangedAlbums: [AlbumInfo] = []
    private var cachedCover: (key: PlaylistSources, url: URL?)?
    private var cachedFolder: (key: PlaylistSources, rows: [TrackRow])?

    public func playlistCover(_ playlist: PlaylistInfo) -> URL? {
        guard let library = session.library else { return nil }
        let key = PlaylistSources(library: session.revision, subscriptions: subscriptions.playlists.revision,
                                  covers: PlaylistCovers.shared.revision, folder: playlist.id)
        if let cachedCover, cachedCover.key == key { return cachedCover.url }
        let url = subscriptions.playlists.pageCover(of: playlist, in: library)
        cachedCover = (key, url)
        return url
    }

    private func folderRows(_ id: String, library: Library) -> [TrackRow] {
        let key = PlaylistSources(library: session.revision, subscriptions: subscriptions.playlists.revision,
                                  covers: 0, folder: id)
        if let cachedFolder, cachedFolder.key == key { return cachedFolder.rows }
        let rows = DetailPane.folderRows(id, library: library) { [subscriptions] in
            subscriptions.playlists.rows(for: $0, library: library)
        }
        cachedFolder = (key, rows)
        return rows
    }
    private var cachedPlaylists: [AlbumInfo] = []
    private var cachedPlaylistSources: PlaylistSources?
    private var cachedRawPlaylists: [AlbumInfo] = []
    private var cachedPlaylistOptions: AlbumBrowserOptions?
    private var cachedArrangedPlaylists: [AlbumInfo] = []
    private var cachedAlbumID: String?
    private var cachedAlbumList: [AlbumInfo] = []
    private var cachedOpenAlbum: AlbumInfo?

    init(session: LibrarySession, navigation: AppNavigation, sources: LibrarySources, podcasts: PodcastController,
         subscriptions: SubscriptionController, appearance: ListAppearance, albumBrowser: AlbumBrowserPreferences? = nil) {
        self.session = session
        self.navigation = navigation
        self.sources = sources
        self.podcasts = podcasts
        self.subscriptions = subscriptions
        self.appearance = appearance
        self.albumBrowser = albumBrowser
    }

    private var page: SidebarItem { navigation.page }

    public func makeAlbumDetail() -> AlbumDetail {
        AlbumDetail(navigation: navigation, session: session)
    }

    public var sidebarAvailable: Bool { !navigation.isDevicePage }
    public var visibleRows: [TrackRow]? { rows(matching: navigation.search) }

    /// Start at the first playable selection in the filtered queue, regardless of click order.
    public var playbackSelection: (track: TrackRow, rows: [TrackRow])? {
        guard !navigation.selectedSongs.isEmpty, let rows = visibleRows else { return nil }
        let selected = Set(navigation.selectedSongs)
        guard let track = rows.first(where: { $0.path != nil && selected.contains($0.id) }) else { return nil }
        return (track, rows)
    }

    /// How the current page arranges its content.
    public var layout: PageLayout { page.layout }
    /// The grid to keep mounted: the page's, or the one behind a playlist opened from its tile.
    public var gridLayout: PageLayout { navigation.gridPage.layout }

    /// Toolbar controls for the current page and open detail state.
    public var toolbarActions: [PageToolbarAction] {
        page.toolbarActions(albumOpen: page == .albums && openAlbum != nil,
                            playlistFolderOpen: navigation.playlistFolder != nil)
    }

    /// Whether the Albums cover grid is shown instead of an open album's track list.
    public var showsAlbumGrid: Bool { layout == .grid(.albums) && openAlbum == nil }

    /// Whether the inline podcast subscription panel replaces the show header and episode list.
    public var showsPodcastAddPanel: Bool {
        toolbarActions.contains(.addPodcast) && navigation.isAddingPodcast
    }

    public var listPage: ListPage? {
        guard let pane, let library = session.library else { return nil }
        return ListPage(shown: self, pane: pane, library: library, session: session, navigation: navigation)
    }

    public var tableViewKey: String { page.tableViewKey }
    public var tableSortScope: String { page.tableSortScope }
    public var usesVideoPlaylists: Bool { page.usesVideoPlaylists }
    public var remembersPickedSongs: Bool { page.remembersPickedSongs }
    public var listsSongs: Bool { page.listsSongs }
    public var currentPlaylistID: String? { usesVideoPlaylists ? navigation.videoPlaylistID : navigation.playlistID }
    public var subscriptionPlaylistID: String? {
        navigation.playlistID.flatMap { subscriptions.playlists[$0] != nil ? $0 : nil }
    }

    public var title: PageTitle? {
        session.library.map {
            let resolvedAlbum = page == .albums ? openAlbum : nil
            return PageTitle(of: page, in: $0, albums: albums, openAlbum: resolvedAlbum,
                             subscription: navigation.playlistID.flatMap { subscriptions.playlists[$0] },
                             audiobooks: sources.audiobooks.count, podcasts: podcasts.shows.count)
        }
    }

    /// The table's songs, whether it is live, and what covers it.
    public var pane: DetailPane? {
        guard let library = session.library else { return nil }
        let pageAlbums = albums
        let resolvedAlbum = page == .albums ? openAlbum : nil
        return DetailPane(
            page: page, library: library, openAlbum: resolvedAlbum, albums: pageAlbums,
            addingPodcast: navigation.isAddingPodcast, noPodcasts: podcasts.shows.isEmpty,
            podcastRows: { [self] in episodes.rows(of: podcast, revision: podcasts.contentRevision) },
            recentPodcastRows: { [self] in episodes.latest(of: podcasts.shows, revision: podcasts.contentRevision) },
            audiobookRows: sources.audiobookRows, scanning: sources.scanning,
            artistSelected: artists != nil, favoriteIcon: appearance.favoriteIcon.rawValue,
            folderRows: { [self] in folderRows($0, library: library) },
            subscribedRows: { [subscriptions] in subscriptions.playlists.rows(for: $0, library: library) },
            isSubscribed: { [subscriptions] in subscriptions.playlists[$0] != nil },
            subscriptionIsEmpty: { [subscriptions] in subscriptions.playlists[$0]?.tracks.isEmpty == true })
    }

    /// The table's songs that match the search; nil when the page has no table.
    public func rows(matching search: String) -> [TrackRow]? {
        guard let pane, var rows = pane.rows else { return nil }
        let collection = pane.listKind == .playlist || pane.listKind == .album
        if pane.listKind.showsListControls || collection, let library = session.library {
            if collection { rows = arrangedTracks(rows, library: library) }
            let scope = navigation.sectionScope
            if navigation.sectionFilter.favoritesOnly(in: scope) {
                if !favoriteSource.sameStorage(as: rows) {
                    favoriteSource = rows
                    favoriteResult = rows.filter(\.isFavorite)
                }
                rows = favoriteResult
            }
            let query = navigation.sectionFilter.query(in: scope)
            rows = trackNarrowing.filter(rows, revision: session.revision, query: query,
                                         same: { $0.sameStorage(as: $1) }) { candidates in
                library.filterMatch(query).map { candidates.filter($0) } ?? candidates
            }
        }
        return searched.filter(rows, query: search.trimmingCharacters(in: .whitespaces))
    }

    /// Filtering a stable order avoids sorting again on every keystroke.
    private func arrangedTracks(_ rows: [TrackRow], library: Library) -> [TrackRow] {
        var options = navigation.sectionFilter.collection(in: navigation.sectionScope)
        options.text = ""
        options.favoritesOnly = false
        guard options.key != .order else { sortedTracks = nil; return rows }
        if let cache = sortedTracks, cache.revision == session.revision, cache.options == options,
           cache.source.sameStorage(as: rows) { return cache.rows }
        let sorted = options.sorted(rows, index: library.filterIndex)
        sortedTracks = (rows, session.revision, options, sorted)
        return sorted
    }

    public var filteredListEmptyState: EmptyStateContent? {
        guard let pane, pane.listKind.showsListControls, pane.tableActive else { return nil }
        let options = navigation.sectionFilter.collection(in: navigation.sectionScope)
        if let empty = options.emptyState { return empty }
        let search = navigation.search.trimmingCharacters(in: .whitespacesAndNewlines)
        return search.isEmpty ? nil : .noResults("songs", search)
    }

    public func trackCounter(_ count: Int) -> String? {
        let scope = navigation.sectionScope
        return SectionCounter.shown(count, .songs, query: navigation.sectionFilter.query(in: scope),
                                    favoritesOnly: navigation.sectionFilter.favoritesOnly(in: scope))
    }

    /// The albums of the page: all of them, or its shelf's.
    public var albums: [AlbumInfo] {
        guard let library = session.library else { return [] }
        return page.albumShelf.map { library.shelfAlbums[$0] ?? [] } ?? library.albums
    }

    /// Filter once so the grid, its counter and its empty state always describe the same folder, section
    /// filter and search. Albums hold only the songs the section filter keeps.
    public func musicGrid(matching search: String) -> (items: [AlbumInfo], cover: EmptyStateContent?, counter: String?) {
        let rawSource: [AlbumInfo]
        let source: [AlbumInfo]
        let filtered: [AlbumInfo]
        let favoritesOnly: Bool
        let filter = navigation.gridFilter.query(in: navigation.gridScope)
        switch gridLayout {
        case .grid(.albums) where showsAlbumGrid:
            rawSource = albums
            let options = albumBrowser?.options ?? AlbumBrowserOptions()
            favoritesOnly = options.favoritesOnly
            source = arrangedAlbums(from: rawSource, options: options)
            filtered = filteredAlbums(source, query: filter)
        case .grid(.playlists):
            rawSource = playlists
            source = arrangedPlaylists(from: rawSource)
            filtered = playlistFilter.filter(source, query: filter)
            favoritesOnly = false
        default:
            return ([], nil, nil)
        }
        let query = (navigation.gridDetail?.origin.search ?? search).trimmingCharacters(in: .whitespacesAndNewlines)
        let items = gridSearch.filter(filtered, query: query)
        let counter = page == .albums
            ? SectionCounter.shown(songTotal.of(items), .songs, query: filter, favoritesOnly: favoritesOnly)
            : SectionCounter.shown(items.count, .playlists, query: filter)
        guard items.isEmpty else { return (items, nil, counter) }
        if !source.isEmpty {
            let subject = page == .albums ? "albums" : "playlists or folders"
            return ([], .noResults(subject, filtered.isEmpty ? filter : query), counter)
        }
        if page == .albums {
            if !rawSource.isEmpty && favoritesOnly {
                return ([], EmptyStateContent(icon: "heart", title: "No Favorite Albums",
                                              message: "Songs marked as favorites fill their album here."), counter)
            }
            return ([], pane?.cover, counter)
        }
        if navigation.gridFolder != nil { return ([], PlaylistKind.folder.emptyState, counter) }
        return ([], EmptyStateContent(icon: "music.note.list", title: "No Playlists Yet",
                                      message: "Create a playlist or folder with + in the sidebar."), counter)
    }

    /// The whole albums behind a filtered grid, for their pages; empty while the filter hides nothing.
    public var wholeAlbums: [AlbumInfo] {
        navigation.sectionFilter.query(in: navigation.pageScope).isEmpty ? [] : albums
    }

    /// The same array while neither the albums nor the filter change, so the grid doesn't reload.
    private func filteredAlbums(_ albums: [AlbumInfo], query: String) -> [AlbumInfo] {
        guard let library = session.library else { return albums }
        return albumNarrowing.filter(albums, revision: session.revision, query: query,
                                     same: { $0.sameStorage(as: $1) }) { candidates in
            library.filterMatch(query).map { library.filtering(candidates, matching: $0) } ?? candidates
        }
    }

    private func arrangedAlbums(from raw: [AlbumInfo], options: AlbumBrowserOptions) -> [AlbumInfo] {
        if cachedBrowserOptions == options, cachedRawAlbums.sameStorage(as: raw) {
            return cachedArrangedAlbums
        }
        let arranged = options.arranging(raw)
        cachedRawAlbums = raw
        cachedBrowserOptions = options
        cachedArrangedAlbums = arranged
        return arranged
    }

    private func arrangedPlaylists(from raw: [AlbumInfo]) -> [AlbumInfo] {
        let options = albumBrowser?.options(for: .playlists) ?? .standard(for: .playlists)
        if cachedPlaylistOptions == options, cachedRawPlaylists.sameStorage(as: raw) {
            return cachedArrangedPlaylists
        }
        cachedRawPlaylists = raw
        cachedPlaylistOptions = options
        cachedArrangedPlaylists = options.arranging(raw)
        return cachedArrangedPlaylists
    }

    /// The album opened in the grid.
    public var openAlbum: AlbumInfo? {
        guard let id = navigation.album else { return nil }
        let list = albums
        if cachedAlbumID == id, cachedAlbumList.sameStorage(as: list) {
            return cachedOpenAlbum
        }
        let found = list.first { $0.id == id }
        cachedAlbumID = id
        cachedAlbumList = list
        cachedOpenAlbum = found
        return found
    }

    /// The playlists and folders of the All Playlists grid: those of the folder open in it, or the top ones.
    /// The same array is returned while nothing shown changes, so the grid neither reloads nor
    /// rebuilds its search keys.
    public var playlists: [AlbumInfo] {
        // Building the cells walks every playlist's songs: only when something they come from changed.
        let sources = PlaylistSources(library: session.revision, subscriptions: subscriptions.playlists.revision,
                                      covers: PlaylistCovers.shared.revision, folder: navigation.gridFolder)
        guard sources != cachedPlaylistSources else { return cachedPlaylists }
        cachedPlaylistSources = sources
        let fresh = session.library.map { subscriptions.playlists.grid(of: navigation.gridFolder, in: $0) } ?? []
        if !fresh.elementsEqual(cachedPlaylists, by: { $0.showsSameCell(as: $1) }) { cachedPlaylists = fresh }
        return cachedPlaylists
    }

    private struct PlaylistSources: Equatable {
        var library: Int, subscriptions: Int, covers: Int, folder: String?
    }

    /// Everything the Browse list is built from: it is built again when any of it changes.
    private struct BrowseKey: Equatable {
        var revision: Int, title: String, favorites: Set<String>, onlyFavorites: Bool, query: String
    }

    private var browseKey: BrowseKey?
    private var cachedBrowse: BrowseIndex.List?

    public var browseList: BrowseIndex.List? {
        guard case .browse(let layout) = layout, let title = layout.allEntryTitle,
              let index = session.library?.browse(for: page), !index.groups.isEmpty else { return nil }
        let key = BrowseKey(revision: session.revision, title: title, favorites: appearance.favoriteArtists,
                            onlyFavorites: navigation.browseOptions.favoritesOnly,
                            query: navigation.sectionFilter.query(in: navigation.pageScope))
        if let cachedBrowse, key == browseKey { return cachedBrowse }
        let shown = browseNarrowing.filter(index, revision: session.revision, query: key.query,
                                           same: { $0.groups.sameStorage(as: $1.groups) }) { candidates in
            guard let library = session.library, let matching = library.filterMatch(key.query) else { return candidates }
            return library.filtering(candidates, matching: matching)
        }
        browseKey = key
        cachedBrowse = BrowseIndex.List(shown, allTitle: title, favorites: key.favorites,
                                        onlyFavorites: key.onlyFavorites, query: key.query)
        return cachedBrowse
    }

    /// Every song of a Browse page's album, whatever the filter keeps: what a cover dropped on it changes.
    public func wholeRows(of album: AlbumInfo) -> [TrackRow] {
        session.library?.browse(for: page)?.albumsByGroup[album.artist]?.first { $0.id == album.id }?.rows ?? album.rows
    }

    public var browseSelection: Set<String> {
        browseList?.selection(navigation.selectedGroups) ?? navigation.selectedGroups
    }

    /// In a Browse page: the artists picked, as one, with their albums.
    public var artists: ArtistSelectionCache.Group? {
        guard let library = session.library, let list = browseList else { return nil }
        return picked.group(library, index: list.index, selected: list.selection(navigation.selectedGroups),
                            allTitle: list.allTitle, options: navigation.browseOptions)
    }

    /// The show picked in the list, or the first one.
    public var podcast: PodcastShow? {
        navigation.podcastShow.flatMap { podcasts.show(id: $0) } ?? podcasts.shows.first
    }
}
