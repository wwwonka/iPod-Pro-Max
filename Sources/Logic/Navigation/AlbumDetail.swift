/// The album opened over a grid. The grid retains its own search, filter and selection.
@MainActor public final class AlbumDetail {
    private let filters: SectionFilterStore
    private let session: LibrarySession?
    public private(set) var source: AlbumInfo?

    /// Standalone presentation for a host without library navigation.
    public init() {
        filters = SectionFilterStore()
        session = nil
    }

    init(navigation: AppNavigation, session: LibrarySession) {
        filters = navigation.filters
        self.session = session
    }

    public func show(_ album: AlbumInfo) -> (album: AlbumInfo, options: CollectionOptions) {
        if source?.id != album.id {
            close()
            filters.value.clear(.album(album.id))
        }
        source = album
        let options = filters.value.collection(in: .album(album.id))
        return (options.album(album, library: session?.library), options)
    }

    public func close() {
        if let source { filters.value.clear(.album(source.id)) }
        source = nil
    }

    public func filter(_ text: String) {
        guard let source else { return }
        filters.value.setText(text, in: .album(source.id))
    }

    public func choose(_ choice: AlbumBrowserMenu.Choice) {
        guard let source else { return }
        filters.value.choose(choice, in: .album(source.id))
    }

    /// Reveal clears only the filters hiding the target. Preserve the selected sort and the grid.
    /// True for any song of the open album: the filters may have been cleared already, by going
    /// back to its page, while the page still shows the filtered songs.
    public func revealHiddenTrack(_ id: String) -> Bool {
        guard let source, source.rows.contains(where: { $0.id == id }) else { return false }
        let scope = SectionScope.album(source.id)
        filters.value.setText("", in: scope)
        filters.value.setFavoritesOnly(false, in: scope)
        return true
    }
}
