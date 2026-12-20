import AppLogic
import Foundation
import LibraryKit
import MediaKit
import SwiftCrossUI
#if canImport(AppKitBackend)
    import AppKit
#endif

extension ContentView {
    private func listWidth(_ key: String, default value: Double) -> Double { listWidths[key] ?? value }

    private func setListWidth(_ width: Double, key: String) {
        listWidths[key] = width
        if let store = portableLibrary?.store { PortablePreferences.shared.change(in: store) { $0.listWidths[key] = width } }
    }

    private var pickedGroups: Binding<Set<String>> {
        Binding(get: { model.shown.browseSelection }, set: { navigation.selectedGroups = $0 })
    }

    /// The page's `Filter`, as its controls show it.
    private func sectionControls(_ counter: String?) -> SectionControls {
        sectionControls(counter, scope: navigation.pageScope, filter: navigation.sectionFilter)
    }
    private func sectionControls(_ counter: String?, scope: SectionScope, filter: SectionFilter) -> SectionControls {
        SectionControls(scope: scope, counter: counter, text: filter.text(in: scope),
                        resetRevision: filter.revision(in: scope), onText: { [navigation] in navigation.filter($0, in: scope) })
    }

    /// The edge of a list column: on the Mac a 1 pt black line that resizes the column when dragged.
    @ViewBuilder
    private func columnEdge(width: Double, onResize: @escaping (Double) -> Void) -> some View {
        #if canImport(AppKitBackend)
        ColumnResizeHandle(width: width, range: 160...480, onResize: onResize, onResizeEnd: onResize)
        #else
        Divider()
        #endif
    }

    /// One layout for every section, so switching never tears the track table down: detaching
    /// an NSTableView from the window is what made each sidebar click cost ~60 ms. Sections
    /// without a table draw over it instead.
    @ViewBuilder
    func detailView(tableRows cachedTableRows: [TrackRow]?) -> some View {
        let shown = model.shown
        if let library, let list = shown.listPage {
            let pane = list.pane
            let layout = shown.layout
            let actions = shown.toolbarActions
            // Opaque: on Windows the window itself is translucent, for the sidebar.
            VStack(spacing: 0) {
                // The device scroll view reaches behind the unified toolbar. Its native content inset
                // keeps the resting content below it, while rubber-band overscroll can fill it.
                if layout != .device {
                    header(actions: actions, title: shown.title)
                } else {
                    #if canImport(AppKitBackend)
                    SearchAnchor(prompt: "Search", text: searchBinding).frame(width: 1, height: 0)
                    #endif
                }
                // On macOS the content is a panel floating over the window's glass.
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        if case .browse(let browse) = layout {
                            browseSidebar(library, options: browse)
                        }
                        VStack(spacing: 0) {
                            detailSubheader(library, layout: layout, shown: shown)
                            // The cover only hides the table: over the group list, it would swallow
                            // the clicks that pick an entry.
                            ZStack {
                                #if canImport(AppKitBackend)
                                // The collection draws above the same mounted table as every other cover.
                                standardTrackTable(library, rows: cachedTableRows, active: list.standardTableActive, list: list)
                                // One opened from a tile is drawn by its grid, over it.
                                if navigation.gridDetail == nil, let playlist = list.collection, let favorite = list.toggleFavorite {
                                    playlistPage(playlist, rows: cachedTableRows, favorite: favorite, library: library, list: list,
                                                 overGrid: false,
                                                 onBack: navigation.canGoBack ? { [navigation] in navigation.closeDetail() } : nil,
                                                 backInNavigationBar: true, hasParentPage: navigation.hasParentPage)
                                }
                                #else
                                standardTrackTable(library, rows: cachedTableRows, active: pane.tableActive, list: list)
                                #endif

                                ForEach(devices.all, id: \.id) { device in
                                    RetainedPage(active: page.deviceID == device.id) {
                                        DeviceView(page: devices.page(for: device)) {
                                            model.play($0, in: $1, artworkFolder: $2, from: device)
                                        }
                                        #if canImport(AppKitBackend)
                                        .background(DevicePageBackground())
                                        #else
                                        .background(WindowBackground())
                                        #endif
                                    }
                                }

                                #if canImport(AppKitBackend)
                                layoutOverlay(library, layout: shown.gridLayout, shown: shown, list: list, rows: cachedTableRows)
                                #else
                                layoutOverlay(library, layout: layout, shown: shown, list: list, rows: cachedTableRows)
                                #endif

                                if shown.showsPodcastAddPanel {
                                    PodcastAddPanel(
                                        onSubscribed: { navigation.open(podcastShow: $0); navigation.isAddingPodcast = false },
                                        onClose: { navigation.isAddingPodcast = false }
                                    )
                                }

                                if layout == .device {
                                    if devices.shown == nil, let cover = pane.cover {
                                        EmptyState(cover)
                                    }
                                } else if !Self.layoutDrawsOwnEmptyState(layout), let cover = pane.cover {
                                    EmptyState(cover)
                                }
                            }
                        }
                    }
                    // The Mac's player shows messages and transfers: no status bar.
                    #if !canImport(AppKitBackend)
                    HStack {
                        Text(model.sources.scanning ? "Checking music folders…" : model.status).font(.system(size: 12))
                        Spacer()
                        if let device = devices.transferring {
                            Button("Cancel Transfer") { devices.transfer.cancel(device) }
                        }
                    }.padding(8)
                    #endif
                }
                #if canImport(AppKitBackend)
                .background(layout == .device ? AnyView(DevicePageBackground()) : AnyView(WindowBackground()))
                // The split view's container mask rounds the corners.
                .cornerRadius(0)
                .padding(.trailing, floatingPanelMargin)
                .padding(.bottom, floatingPanelMargin)
                #endif
            }
            #if !canImport(AppKitBackend)
            .background(WindowBackground())
            #endif
        } else {
            WindowBackground()
        }
    }

    @ViewBuilder
    private func browseSidebar(_ library: Library, options: PageLayout.BrowseOptions) -> some View {
        let width = listWidth(options.widthKey, default: options.defaultWidth)
        switch options.source {
        case .libraryGroups:
            if let browse = model.shown.browseList {
                GroupList(
                    groups: browse.displayed, tracksByGroup: browse.index.rowsByGroup,
                    sectionIcon: page.icon, favoriteIcon: model.appearance.favoriteIcon,
                    showsSyncCheckboxes: true,
                    artworkFolder: library.artworkFolder,
                    playlists: library.playlists,
                    onAddToPlaylist: { session.addTracks($0, toPlaylist: $1) },
                    onChoosePhoto: options.allowsGroupPhoto ? { chooseArtistPhoto($0) } : nil,
                    onPlay: { model.play($0, in: $1) },
                    selection: pickedGroups
                )
                .frame(width: width.rounded())
                columnEdge(width: width) { setListWidth($0, key: options.widthKey) }
            }
        case .podcasts:
            if !model.podcasts.shows.isEmpty {
                PodcastShowList(selectedID: Binding(get: { model.shown.podcast?.id }, set: { navigation.open(podcastShow: $0) }))
                    .frame(width: width.rounded())
                columnEdge(width: width) { setListWidth($0, key: options.widthKey) }
            }
        }
    }

    @ViewBuilder
    private func detailSubheader(_ library: Library, layout: PageLayout, shown: ShownPage) -> some View {
        switch layout {
        case .grid(.albums):
            if let album = shown.openAlbum {
                MusicAlbumHeader(
                    album: album, artworkFolder: library.artworkFolder,
                    onPlay: {
                        if let first = album.rows.first(where: { $0.path != nil }) {
                            model.play(first, in: album.rows)
                        }
                    }
                )
                Divider()
            }
        case .browse(let options) where options.source == .podcasts:
            if !shown.showsPodcastAddPanel, let show = shown.podcast {
                PodcastShowHeader(
                    show: show, devices: devices.all.filter(\.supportsPodcasts).map(\.id),
                    isBusy: { devices.busy.contains($0) },
                    onSync: { devices.sendPodcasts(to: $0) },
                    onUnsubscribe: { model.podcasts.unsubscribe(showID: show.id); navigation.open(podcastShow: nil) }
                )
                Divider()
            }
        #if !canImport(AppKitBackend)
        case .collection:
            if let subPlaylistID = navigation.playlistID,
               subscriptions.playlists[subPlaylistID] != nil {
                SubscriptionHeaderView(
                    playlistID: subPlaylistID,
                    revision: subscriptions.playlists.revision,
                    onChangeCover: { pickCoverImage(forPlaylistID: subPlaylistID) }
                )
                Divider()
            }
        #endif
        case .list, .grid, .browse, .collection, .photos, .device:
            EmptyView()
        }
    }

    #if canImport(AppKitBackend)
    private func playlistPage(_ playlist: PlaylistInfo, rows: [TrackRow]?, favorite: @escaping ([String], Bool) -> Void,
                              library: Library, list: ListPage, overGrid: Bool? = nil, onBack: (() -> Void)? = nil,
                              backInNavigationBar: Bool = false, hasParentPage: Bool = false) -> PlaylistPage {
        let id = playlist.id
        return PlaylistPage(
            playlist: playlist, rows: rows ?? [],
            hidingSearch: list.pane.search(search, hiding: rows),
            coverURL: model.shown.playlistCover(playlist),
            artworkFolder: library.artworkFolder,
            playlists: list.playlists, revision: subscriptions.playlists.revision,
            onPlay: { model.play($0, in: $1) },
            onToggleFavorite: favorite,
            onAddToPlaylist: list.add, onRemoveFromPlaylist: list.remove,
            onReorder: list.reorder, onSelection: list.select,
            options: navigation.sectionFilter.collection(in: .playlist(id)),
            onFilter: { [navigation] in navigation.filter($0, in: .playlist(id)) },
            onChoice: { [navigation] in navigation.chooseCollection($0, in: .playlist(id)) },
            onChangeCover: { pickCoverImage(forPlaylistID: id) },
            onRename: { session.renamePlaylist(id, to: $0) },
            overGrid: overGrid, onBack: onBack, backInNavigationBar: backInNavigationBar,
            hasParentPage: hasParentPage
        )
    }

    /// The playlist opened from a tile of the grid shown.
    private func openedPlaylist(_ library: Library, list: ListPage, rows: [TrackRow]?) -> PlaylistPage? {
        guard navigation.gridDetail != nil, let playlist = list.collection, let favorite = list.toggleFavorite else { return nil }
        return playlistPage(playlist, rows: rows, favorite: favorite, library: library, list: list,
                            overGrid: true,
                            onBack: { [navigation] in
                                // A second Back while the page fades must not also leave the folder.
                                if navigation.gridDetail != nil { navigation.closeDetail() }
                            }, backInNavigationBar: true)
    }
    #endif

    @ViewBuilder
    private func layoutOverlay(_ library: Library, layout: PageLayout, shown: ShownPage, list: ListPage, rows: [TrackRow]?) -> some View {
        switch layout {
        case .grid(.games):
            GamesView(
                store: portableLibrary?.store, query: search, artworkSizes: gridArtworkSizes,
                onArtworkSizesChange: { gridArtworkSizes = $0 },
                onAddFolder: { await model.sources.add(.games, folder: $0) },
                onRemoveFolder: { await model.sources.remove($0) },
                browserOptions: albumBrowser.value.options(for: .games),
                onBrowserOptionsChange: { AppModel.shared.albumBrowser.set($0, for: .games) },
                scope: navigation.pageScope,
                filter: navigation.sectionFilter.text(in: navigation.pageScope),
                filterRevision: navigation.sectionFilter.revision(in: navigation.pageScope),
                onFilter: { [navigation, scope = navigation.pageScope] in navigation.filter($0, in: scope) }
            )
        case .grid(let kind):
            if kind == .playlists || shown.showsAlbumGrid {
                let grid = shown.musicGrid(matching: search)
                let controls = sectionControls(grid.counter, scope: navigation.gridScope, filter: navigation.gridFilter)
                ZStack {
                    let page = GridPage(
                        section: kind, items: grid.items, artworkFolder: library.artworkFolder, query: "",
                        artworkSizes: gridArtworkSizes, store: portableLibrary?.store,
                        action: .expand(onSelect: { id in
                            if kind == .playlists {
                                navigation.open(gridPlaylist: id)
                            } else {
                                navigation.open(album: id)
                            }
                        }, onPlay: { model.play($0, in: $1) }),
                        onToggleFavorite: kind == .albums ? { session.setFavorite($1, ids: $0) } : nil,
                        browserOptions: albumBrowser.value.options(for: kind),
                        onBrowserOptionsChange: { AppModel.shared.albumBrowser.set($0, for: kind) },
                        sectionControls: controls,
                        emptyCover: grid.cover,
                        makeAlbumDetail: shown.makeAlbumDetail,
                        pageAlbums: kind == .albums ? shown.wholeAlbums : nil,
                        contentIdentity: kind == .playlists ? navigation.gridFolder ?? "root" : nil,
                        backInNavigationBar: true,
                        onGridBack: navigation.gridFolder != nil && navigation.gridDetail == nil
                            ? { [navigation] in navigation.closeDetail() } : nil,
                        albumDetailID: kind == .albums ? navigation.gridAlbum : nil,
                        onOpenAlbum: { [navigation] in navigation.open(gridAlbum: $0) },
                        onCloseDetail: { [navigation] in navigation.closeDetail() },
                        registerBackInterceptor: { [navigation] in navigation.interceptGridBack = $0 },
                        onArtworkSizesChange: { gridArtworkSizes = $0 }
                    )
                    #if canImport(AppKitBackend)
                    page.showing(openedPlaylist(library, list: list, rows: rows))
                    #else
                    page
                    if let cover = grid.cover {
                        EmptyState(cover)
                    }
                    #endif
                }
            }
        case .browse(let options) where options.source == .libraryGroups:
            if let group = shown.artists, let title = options.allEntryTitle {
                ArtistDetail(
                    controls: BrowseControls(allTitle: title, options: navigation.browseOptions,
                                             section: sectionControls(shown.browseList?.counter),
                                             icon: model.appearance.favoriteIcon,
                                             favorite: group.favorite,
                                             onToggle: { if let name = group.photoArtist { model.appearance.toggleArtist(name) } },
                                             onChoice: navigation.chooseBrowseOption,
                                             wholeRows: { shown.wholeRows(of: $0) }),
                    artist: group.artist, albums: group.albums, artworkFolder: library.artworkFolder,
                    playlists: library.playlists,
                    devices: devices.ids, isBusy: { devices.busy.contains($0) },
                    onSend: { devices.send($0, to: $1) },
                    onAddToPlaylist: { session.addTracks($0, toPlaylist: $1) },
                    onChoosePhoto: { if let name = group.photoArtist { chooseArtistPhoto(name) } },
                    query: search.trimmingCharacters(in: .whitespaces),
                    allowsPhotoSelection: group.photoArtist != nil,
                    onPlay: { model.play($0, in: $1) },
                    onToggleFavorite: { session.setFavorite($1, ids: $0) }
                )
            }
        case .photos:
            PhotosView(
                store: portableLibrary?.store, devices: devices.all.filter(\.generation.supportsPhotos).map(\.id),
                isBusy: { devices.busy.contains($0) },
                onSync: { devices.sendPhotos(to: $0) },
                onAddFolder: { await model.sources.add(.photos, folder: $0) },
                onRemoveFolder: { await model.sources.remove($0) }
            )
        case .list, .browse, .collection, .device:
            EmptyView()
        }
    }

    private func trackControls(_ count: Int) -> TrackControls {
        let scope = navigation.sectionScope
        return TrackControls(section: sectionControls(model.shown.trackCounter(count)),
                             favoritesOnly: navigation.sectionFilter.favoritesOnly(in: scope),
                             empty: count == 0 ? model.shown.filteredListEmptyState : nil,
                             onFavorites: { [navigation] in navigation.filterFavoritesOnly($0, in: scope) })
    }

    private func standardTrackTable(_ library: Library, rows: [TrackRow]?, active: Bool, list: ListPage) -> some View {
        TrackTable(
            rows: rows, isActive: active,
            onPlay: { model.play($0, in: $1) },
            artworkFolder: library.artworkFolder,
            playlists: list.playlists, onAddToPlaylist: list.add,
            currentPlaylistID: list.currentPlaylistID, onRemoveFromPlaylist: list.remove,
            onReorderPlaylist: list.reorder, onSelectionChange: list.select,
            viewKey: list.viewKey, sortScope: list.sortScope, listKind: list.kind,
            trackControls: list.kind.showsListControls && rows != nil ? trackControls(rows?.count ?? 0) : nil,
            onToggleFavorite: list.toggleFavorite, subscriptionPlaylistID: list.subscriptionPlaylistID
        )
    }

    /// Always the same view type, with only its strings and controls changing: swapping the
    /// whole header made SwiftCrossUI re-add every sibling, the table included.
    private func header(actions: [PageToolbarAction], title: PageTitle?) -> some View {
        DetailHeader(title: title?.title ?? "", subtitle: title?.subtitle ?? "",
                     onBack: navigation.canGoBack ? { navigation.closeDetail() } : nil) {
            ForEach(actions, id: \.self) { action in
                toolbarControl(action)
            }
            SearchField(prompt: "Search", text: searchBinding)
        }
    }

    @ViewBuilder
    private func toolbarControl(_ action: PageToolbarAction) -> some View {
        switch action {
        case .addMusic:
            ToolbarButton(icon: "plus") { Task { await configureMusic() } }
        case .refreshLibrary:
            ToolbarButton(icon: "arrow.clockwise") { Task { await model.sources.open(refresh: true) } }
        case .albumFilter:
            AlbumFilterButton(options: albumBrowser.value.options) {
                var next = albumBrowser.value.options
                next.favoritesOnly.toggle()
                AppModel.shared.albumBrowser.set(next)
            }
        case .addAudiobooks:
            ToolbarButton(icon: "plus") { Task { await configureAudiobooks() } }
        case .addPodcast:
            ToolbarButton(icon: "plus") { navigation.isAddingPodcast.toggle() }
        case .refreshPodcasts:
            ToolbarButton(icon: "arrow.clockwise") { Task { await model.podcasts.refreshAll() } }
        case .renameVideoPlaylist(let id):
            #if canImport(AppKitBackend)
            Button("Rename…") { model.playlists.renameVideoPlaylist(id) }.titleBarControl()
            #endif
        case .deleteVideoPlaylist(let id):
            #if canImport(AppKitBackend)
            Button("Delete…") { model.playlists.deleteVideoPlaylist(id) }.titleBarControl()
            #endif
        }
    }

    /// Music grids own their search results. Mac collections draw the state below the header.
    static func layoutDrawsOwnEmptyState(_ layout: PageLayout) -> Bool {
        #if canImport(AppKitBackend)
        if case .collection = layout { return true }
        #endif
        return layout == .grid(.albums) || layout == .grid(.playlists)
    }
}
