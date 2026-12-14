import Foundation
import LibraryKit

/// What the page shown contains, gathered from the controllers that know: its title, its songs, its
/// covers, and what replaces them when there is nothing. Asking again without a change is cheap.
@MainActor
public final class ShownPage {
    private let session: LibrarySession, navigation: AppNavigation, sources: LibrarySources
    private let podcasts: PodcastController, subscriptions: SubscriptionController, appearance: ListAppearance
    private let picked = ArtistSelectionCache(), episodes = PodcastRows(), searched = SearchCache()

    init(session: LibrarySession, navigation: AppNavigation, sources: LibrarySources, podcasts: PodcastController,
         subscriptions: SubscriptionController, appearance: ListAppearance) {
        self.session = session
        self.navigation = navigation
        self.sources = sources
        self.podcasts = podcasts
        self.subscriptions = subscriptions
        self.appearance = appearance
    }

    private var page: SidebarItem { navigation.page }

    public var title: PageTitle? {
        session.library.map {
            PageTitle(of: page, in: $0, albums: albums, openAlbum: openAlbum,
                      subscription: navigation.playlistID.flatMap { subscriptions.playlists[$0] },
                      audiobooks: sources.audiobooks.count, podcasts: podcasts.shows.count)
        }
    }

    /// The table's songs, whether it is live, and what covers it.
    public var pane: DetailPane? {
        guard let library = session.library else { return nil }
        return DetailPane(
            page: page, library: library, selectedAlbumID: navigation.album, albums: albums,
            addingPodcast: navigation.isAddingPodcast, noPodcasts: podcasts.shows.isEmpty,
            podcastRows: { [self] in episodes.rows(of: podcast, revision: podcasts.contentRevision) },
            recentPodcastRows: { [self] in episodes.latest(of: podcasts.shows, revision: podcasts.contentRevision) },
            audiobookRows: sources.audiobookRows, scanning: sources.scanning,
            artistSelected: artists != nil, favoriteIcon: appearance.favoriteIcon.rawValue,
            subscribedRows: { [subscriptions] in subscriptions.playlists.rows(for: $0, library: library) },
            isSubscribed: { [subscriptions] in subscriptions.playlists[$0] != nil },
            subscriptionIsEmpty: { [subscriptions] in subscriptions.playlists[$0]?.tracks.isEmpty == true })
    }

    /// The table's songs that match the search; nil when the page has no table.
    public func rows(matching search: String) -> [TrackRow]? {
        pane?.rows.map { searched.filter($0, query: search.trimmingCharacters(in: .whitespaces)) }
    }

    /// The albums of the page: all of them, or its shelf's.
    public var albums: [AlbumInfo] {
        guard let library = session.library else { return [] }
        return page.albumShelf.map { library.shelfAlbums[$0] ?? [] } ?? library.albums
    }

    /// The album opened in the grid.
    public var openAlbum: AlbumInfo? {
        navigation.album.flatMap { id in albums.first { $0.id == id } }
    }

    /// The playlists and folders of the All Playlists grid: those of the folder open in it, or the top ones.
    public var playlists: [AlbumInfo] {
        session.library.map { subscriptions.playlists.grid(of: navigation.playlistFolder, in: $0) } ?? []
    }

    /// In a Browse page: the artists picked, as one, with their albums.
    public var artists: ArtistSelectionCache.Group? {
        guard let library = session.library, let index = library.browse(for: page) else { return nil }
        return picked.group(library, index: index, selected: navigation.selectedGroups)
    }

    /// The show picked in the list, or the first one.
    public var podcast: PodcastShow? {
        navigation.podcastShow.flatMap { podcasts.show(id: $0) } ?? podcasts.shows.first
    }
}
