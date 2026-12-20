import Foundation
import LibraryKit

/// Where the user is: the page shown, what is open or picked in it, and the page each section goes
/// back to. Remembers it all between launches. Views read it and say where the user wants to go.
@MainActor
public final class AppNavigation {
    /// A page as the user left it, to come back to exactly that.
    public struct Place {
        public internal(set) var page: SidebarItem = .music
        /// The album open in the Albums grid.
        var album: String?
        /// The album overlay open over the native Albums grid while the grid stays mounted.
        var gridAlbum: String?
        /// The folder open in the All Playlists grid; nil at its top level.
        var playlistFolder: String?
        /// The playlist opened from a grid's tile: `page` is that playlist's.
        var detail: GridDetail?
        /// The groups picked in each Browse view (Artists, Soundtracks, Classical), by page name.
        var groups: [String: Set<String>] = ["artists": [NamedGroup.allArtistsID]]
        var podcastShow: UUID?
    }

    public let didChange = ChangeSignal()
    /// The window's search filters both the page and the player's selection.
    public var search: String {
        get { searchText }
        set {
            guard newValue != searchText else { return }
            searchText = newValue
            didChange.send()
        }
    }
    private var searchText = ""
    /// The `Filter` of each section: apart from `search`, and forgotten when the page changes.
    let filters = SectionFilterStore()
    public var sectionFilter: SectionFilter { filters.value }
    public private(set) var place = Place()
    public private(set) var selectedSongs: [String] = []
    /// The Podcasts page shows how to add one instead of its episodes.
    public var isAddingPodcast = false { didSet { didChange.send() } }
    /// The order the user gave the rows of each sidebar section, by section title.
    public private(set) var sidebarOrder: [String: [String]] = [:]
    /// Library entries hidden with Edit Sidebar; nil keeps the defaults (`SidebarEntries`).
    public private(set) var hiddenEntries: [String]?
    /// The user went to this page (not one the app shows by itself).
    public var onGo: (SidebarItem) -> Void = { _ in }
    /// Runs before `closeDetail()` when a native grid overlay is mounted: starts its close transition
    /// immediately and returns `true` while that fade-out is still running so duplicate Back triggers
    /// never pop the underlying folder or previous page.
    public var interceptGridBack: (() -> Bool)?

    /// The page last shown in each section, by section name.
    private var lastPages: [String: String] = [:]
    /// One user-navigated page to return to; detail overlays keep their richer origin separately.
    private var previousPage: SidebarItem?
    /// Where the choices are saved, once the saved ones are back.
    private var store: PortableLibraryStore?
    private let session: LibrarySession
    private let preferences: PortablePreferences

    public init(session: LibrarySession, preferences: PortablePreferences) {
        self.session = session
        self.preferences = preferences
    }

    // MARK: Where we are

    public var page: SidebarItem { place.page }
    public var album: String? { place.album }
    public var gridAlbum: String? { place.gridAlbum }
    public var playlistFolder: String? { place.playlistFolder }
    public var podcastShow: UUID? { place.podcastShow }
    public var isDevicePage: Bool { if case .device = page { true } else { false } }
    public var playlistID: String? { if case .playlist(let id) = page { id } else { nil } }
    public var videoPlaylistID: String? { if case .videoPlaylist(let id) = page { id } else { nil } }
    /// The page shown was opened from another one (a folder, an album or a playlist opened inside a page),
    /// as opposed to a first-level page reached from the sidebar: only such a page shows the Back chevron.
    public var hasParentPage: Bool {
        gridDetail != nil || gridAlbum != nil || album != nil || playlistFolder != nil
    }
    public var canGoBack: Bool {
        gridDetail != nil || gridAlbum != nil || album != nil || playlistFolder != nil || previousPage != nil
    }

    /// The groups picked in this page's Browse view.
    public var selectedGroups: Set<String> {
        get {
            if let selection = place.groups[browseKey] { return selection }
            if case .browse(let options) = page.layout, options.allEntryTitle != nil { return [NamedGroup.allArtistsID] }
            return []
        }
        set { place.groups[browseKey] = newValue; didChange.send() }
    }
    private var browseKey: String {
        return page.persistentName ?? ""
    }

    private var browseOptionsByPage: [String: AlbumBrowserOptions] = [:]
    public var browseOptions: AlbumBrowserOptions { browseOptionsByPage[browseKey] ?? .artistAlbums }

    public func chooseBrowseOption(_ choice: AlbumBrowserMenu.Choice) {
        var next = browseOptions
        guard AlbumBrowserMenu.apply(choice, to: &next) else { return }
        browseOptionsByPage[browseKey] = next
        didChange.send()
    }

    // MARK: The grid behind an open playlist

    /// The playlist shown over the grid it was opened from; nil for one reached any other way.
    public var gridDetail: GridDetail? {
        guard let detail = place.detail, playlistID == detail.playlistID else { return nil }
        return detail
    }
    /// What the grid shows: where the user is, or where they were when they opened one of its playlists.
    public var gridPage: SidebarItem { gridDetail?.origin.page ?? page }
    public var gridFolder: String? { gridDetail.map(\.origin.folder) ?? playlistFolder }
    public var gridFilter: SectionFilter { gridDetail?.origin.filter ?? sectionFilter }
    public var gridScope: SectionScope { gridDetail.map { .page($0.origin.page.persistentName ?? "") } ?? pageScope }

    // MARK: Filtering a section

    /// The page's own section: a grid keeps it while an album page is open over it.
    public var pageScope: SectionScope {
        playlistID.map { .playlist($0) } ?? .page(page.persistentName ?? "")
    }
    /// The section in front: the album open over the grid, or the page's.
    public var sectionScope: SectionScope { album.map { .album($0) } ?? pageScope }

    public func filter(_ text: String, in scope: SectionScope) {
        if filters.value.setText(text, in: scope) { didChange.send() }
    }
    public func chooseCollection(_ choice: AlbumBrowserMenu.Choice, in scope: SectionScope) {
        guard scope == sectionScope else { return }
        filters.value.choose(choice, in: scope)
        didChange.send()
    }

    func canReorderPlaylist(_ id: String) -> Bool {
        playlistID == id && sectionFilter.collection(in: .playlist(id)).permitsReorder(search: search)
    }

    public func filterFavoritesOnly(_ on: Bool, in scope: SectionScope) {
        if filters.value.setFavoritesOnly(on, in: scope) { didChange.send() }
    }

    // MARK: Going somewhere

    /// The user picked a page. Picking the one already shown closes what is open in it.
    public func go(to page: SidebarItem) {
        if page == place.page {
            if page.isAlbumGrid, album != nil || gridAlbum != nil {
                place.gridAlbum = nil
                open(album: nil)
            }
            if page == .allPlaylists, playlistFolder != nil { open(playlistFolder: nil) }
            return
        }
        previousPage = place.page
        leave(for: page)
    }

    private func leave(for page: SidebarItem, detail: GridDetail? = nil) {
        place.album = nil
        place.gridAlbum = nil
        place.playlistFolder = nil
        place.detail = detail
        selectedSongs = []
        if case .browse(let options) = page.layout, options.allEntryTitle != nil,
           let key = page.persistentName, place.groups[key]?.isEmpty != false {
            place.groups[key] = [NamedGroup.allArtistsID]
        }
        show(page)
        onGo(page)
    }

    /// The user picked a section in the rail: it opens on the page they left it on.
    public func open(section: SidebarItem) {
        let isSection = section.media?.persistentName != nil
        go(to: isSection ? lastPage(of: section.media!) : section)
    }

    /// Shows a page without closing what is open in the others (an iPod just connected).
    public func show(_ page: SidebarItem) {
        if page != place.page { filters.value.reset() }
        place.page = page
        if let section = page.media?.persistentName, let name = page.persistentName { lastPages[section] = name }
        save()
        didChange.send()
    }

    /// Back to a place, with this song picked in it.
    public func go(backTo place: Place, selecting song: String) {
        // The song revealed must not stay hidden by a filter.
        filters.value.reset()
        self.place = place
        selectedSongs = [song]
        save()
        didChange.send()
    }

    public func open(album: String?) {
        if album != place.album { filters.value.resetDetails() }
        place.album = album
        didChange.send()
    }
    public func open(gridAlbum: String?) {
        guard gridAlbum != place.gridAlbum else { return }
        place.gridAlbum = gridAlbum
        didChange.send()
    }
    public func open(playlistFolder: String?) {
        // A folder is another grid: it starts unfiltered.
        if playlistFolder != place.playlistFolder { filters.value.reset() }
        place.playlistFolder = playlistFolder
        didChange.send()
    }
    /// Closes any item or folder opened inside the current grid page, or returns to the previous page.
    public func closeDetail() {
        if interceptGridBack?() == true { return }
        if let origin = gridDetail?.origin { return goBack(to: origin) }
        if place.gridAlbum != nil {
            place.gridAlbum = nil
            didChange.send()
            return
        }
        if place.album != nil || place.playlistFolder != nil {
            if place.playlistFolder != nil { filters.value.reset() } else { filters.value.resetDetails() }
            place.album = nil
            place.playlistFolder = nil
            didChange.send()
        } else if let previous = previousPage {
            previousPage = nil
            leave(for: existing(previous))
        }
    }
    private func goBack(to origin: GridDetail.Origin) {
        place.detail = nil
        place.page = origin.page
        // The folder may have been deleted while its playlist was open.
        place.playlistFolder = origin.folder.flatMap { id in
            session.library?.playlists.contains { $0.id == id } == true ? id : nil
        }
        selectedSongs = []
        filters.value = origin.filter
        searchText = origin.search
        show(origin.page)
    }
    public func open(podcastShow: UUID?) { place.podcastShow = podcastShow; didChange.send() }

    /// Opens the stable destination produced by the global Search projection.
    public func open(_ destination: GlobalSearchDestination) {
        switch destination {
        case .page(let page):
            go(to: page)
        case .musicTrack(let id):
            go(to: .music)
            select(songs: [id])
        case .musicArtist(let id):
            go(to: .artists)
            selectedGroups = [id]
        case .musicAlbum(let id):
            go(to: .albums)
            open(album: id)
        case .playlist(let id):
            go(to: .playlist(id))
        case .podcastShow(let id):
            go(to: .podcasts)
            open(podcastShow: UUID(uuidString: id))
        case .podcastEpisode(let showID, let episodeID):
            go(to: .podcasts)
            open(podcastShow: UUID(uuidString: showID))
            select(songs: [episodeID])
        case .audiobook(let id):
            go(to: .audiobooks)
            _ = id
        case .audiobookChapter(let bookID, let chapterID):
            go(to: .audiobooks)
            select(songs: [chapterID])
            _ = bookID
        case .video(let id):
            go(to: .videos)
            select(songs: [id])
        }
    }
    /// A cell of the All Playlists grid: a folder opens its own grid, a playlist the page the
    /// sidebar leads to, over the grid. The grid's search found the cell: it doesn't apply inside.
    public func open(gridPlaylist id: String) {
        let id = SubscribedPlaylists.playlistID(inGrid: id)
        guard let playlist = session.library?.playlists.first(where: { $0.id == id }) else { return }
        if playlist.isFolder {
            search = ""
            open(playlistFolder: id)
            return
        }
        guard page.layout == .grid(.playlists) else { return go(to: .playlist(id)) }
        let origin = GridDetail.Origin(page: page, folder: playlistFolder, search: search, filter: sectionFilter)
        searchText = ""
        leave(for: .playlist(id), detail: GridDetail(playlistID: id, origin: origin))
    }
    public func select(songs: [String]) {
        guard songs != selectedSongs else { return }
        selectedSongs = songs
        didChange.send()
    }

    /// The page a section opens on.
    public func lastPage(of section: SidebarItem) -> SidebarItem {
        guard let key = section.persistentName, let saved = lastPages[key].flatMap(SidebarItem.init(persistentName:)),
              saved.media == section else { return section }
        return existing(saved)
    }

    /// The page itself, or its section's own once its playlist is deleted.
    private func existing(_ page: SidebarItem) -> SidebarItem {
        let library = session.library
        switch page {
        case .playlist(let id) where library?.playlists.contains(where: { $0.id == id }) != true: return .music
        case .videoPlaylist(let id) where library?.videoPlaylists.contains(where: { $0.id == id }) != true: return .videos
        default: return page
        }
    }

    // MARK: Arranging the sidebar

    /// The rows of a section, dragged to another order. Playlists keep theirs in the library.
    public func reorder(_ section: String, to items: [SidebarItem]) {
        switch section {
        case "Playlists":
            session.reorderPlaylists(items.compactMap { if case .playlist(let id) = $0 { id } else { nil } })
        case "Video Playlists":
            session.reorderVideoPlaylists(items.compactMap { if case .videoPlaylist(let id) = $0 { id } else { nil } })
        default:
            let names = items.compactMap(\.persistentName)
            sidebarOrder[section] = names
            if let store { preferences.change(in: store) { $0.sidebarOrder[section] = names } }
            didChange.send()
        }
    }

    /// Edit Sidebar: shows or hides one Library entry, leaving its page if it was open.
    public func toggleEntry(_ name: String) {
        let hidden = SidebarEntries.toggling(name, hidden: hiddenEntries)
        hiddenEntries = hidden
        if let store { preferences.change(in: store) { $0.hiddenSidebarEntries = hidden } }
        leaveHiddenPage()
        didChange.send()
    }

    private func leaveHiddenPage() {
        if let name = page.persistentName, let other = SidebarEntries.replacement(for: name, hidden: hiddenEntries),
           let item = SidebarItem(persistentName: other) { show(item) }
    }

    // MARK: Between launches

    /// Brings back what the user left, and remembers from now on. `stayingOnDevice`: the launch
    /// opened an iPod's page, which the last page must not replace.
    public func restore(_ settings: PortableSettings?, store: PortableLibraryStore, stayingOnDevice: Bool) {
        lastPages = settings?.sectionTabs ?? [:]
        sidebarOrder = settings?.sidebarOrder ?? [:]
        hiddenEntries = settings?.hiddenSidebarEntries
        if page == .music, settings?.musicViewMode == Self.artistsMode { place.page = .artists }
        self.store = store
        leaveHiddenPage()
        if let last = settings?.lastTab.flatMap(SidebarItem.init(persistentName:)) {
            if let section = last.media?.persistentName, lastPages[section] == nil { lastPages[section] = last.persistentName }
            if !stayingOnDevice { return show(existing(last)) }
        }
        didChange.send()
    }

    private func save() {
        guard let store else { return }
        let page = page
        preferences.change(in: store) {
            // Artists was once a way to show Songs; the file still says it for older versions.
            if page == .artists || page == .music { $0.musicViewMode = page == .artists ? Self.artistsMode : "All Songs" }
            guard let name = page.persistentName, let section = page.media?.persistentName else { return }
            $0.lastTab = name
            $0.sectionTabs[section] = name
        }
    }
    private nonisolated static let artistsMode = "By Artist"
}
