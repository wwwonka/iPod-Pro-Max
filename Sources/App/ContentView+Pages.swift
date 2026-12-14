import AppLogic
import Foundation
import LibraryKit
import MediaKit
import SwiftCrossUI
#if canImport(AppKitBackend)
    import AppKit
#endif

extension ContentView {
    /// The page whose list width applies: Artists, or the shelf's own.
    var listWidthKey: String { page.albumShelf == nil ? "artists" : page.persistentName ?? "artists" }
    private func listWidth(_ page: String, default value: Double) -> Double { listWidths[page] ?? value }

    private func setListWidth(_ width: Double, page: String) {
        listWidths[page] = width
        if let store = portableLibrary?.store { PortablePreferences.shared.change(in: store) { $0.listWidths[page] = width } }
    }

    private var pickedGroups: Binding<Set<String>> {
        Binding(get: { navigation.selectedGroups }, set: { navigation.selectedGroups = $0 })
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
        if let library {
            // Opaque: on Windows the window itself is translucent, for the sidebar.
            VStack(spacing: 0) {
                // The iPod scroll view reaches behind the unified toolbar. Its native content inset
                // keeps the resting content below it, while rubber-band overscroll can fill it.
                if !navigation.isDevicePage {
                    header(library)
                } else {
                    #if canImport(AppKitBackend)
                    SearchAnchor(prompt: "Search", text: $search).frame(width: 1, height: 0)
                    #endif
                }
                // On macOS the content is a panel floating over the window's glass.
                VStack(spacing: 0) {
                #if canImport(AppKitBackend)
                PanelAnchor().frame(width: 0, height: 0)
                #endif
                HStack(spacing: 0) {
                    if let browse = library.browse(for: page), !browse.groups.isEmpty {
                        ArtistList(artists: browse.groups, tracksByArtist: browse.rowsByGroup,
                                   showsAllArtists: page == .artists,
                                   showsSyncCheckboxes: true,
                                   artworkFolder: library.artworkFolder,
                                   playlists: library.playlists,
                                   onAddToPlaylist: addTracksToPlaylist,
                                   onChoosePhoto: page == .artists ? { chooseArtistPhoto($0) } : nil,
                                   onPlay: { row, displayed in startPlayback(row, displayed: displayed, library: library) },
                                   selection: pickedGroups)
                            .frame(width: Int(listWidth(listWidthKey, default: 250)))
                        columnEdge(width: listWidth(listWidthKey, default: 250)) { setListWidth($0, page: listWidthKey) }
                    }
                    if page == .podcasts && !PodcastController.shared.shows.isEmpty {
                        PodcastShowList(revision: podcastRevision, selectedID: Binding(get: { currentShow?.id }, set: { navigation.open(podcastShow: $0) }))
                            .frame(width: Int(listWidth("podcasts", default: 260)))
                        columnEdge(width: listWidth("podcasts", default: 260)) { setListWidth($0, page: "podcasts") }
                    }
                    VStack(spacing: 0) {
                    if page.isAlbumGrid, let id = navigation.album,
                       let album = gridAlbums(library).first(where: { $0.id == id }) {
                        MusicAlbumHeader(album: album, artworkFolder: library.artworkFolder,
                            onPlay: { if let first = album.rows.first(where: { $0.path != nil }) {
                                startPlayback(first, displayed: album.rows, library: library)
                            } })
                        Divider()
                    }
                    if page == .podcasts, !addingPodcast, let show = currentShow {
                        PodcastShowHeader(show: show, revision: podcastRevision, devices: ipods.filter(\.supportsPodcasts).map(\.id),
                            isBusy: { busyDevices.contains($0) },
                            onSync: { name in
                                guard let device = ipod(named: name), let loaded = portableLibrary else { return }
                                MusicTransfer.shared.enqueuePodcasts(shows: PodcastController.shared.shows, device: device, loaded: loaded)
                            },
                            onUnsubscribe: { PodcastController.shared.unsubscribe(showID: show.id); navigation.open(podcastShow: nil) })
                        Divider()
                    }
                    #if !canImport(AppKitBackend)
                    if let subPlaylistID = navigation.playlistID,
                       SubscriptionController.shared.subscription(forPlaylistID: subPlaylistID) != nil {
                        SubscriptionHeaderView(
                            playlistID: subPlaylistID,
                            revision: subscriptionRevision,
                            onChangeCover: { pickCoverImage(forPlaylistID: subPlaylistID) }
                        )
                        Divider()
                    }
                    #endif
                    let pane = detailPane(library)
                    // The cover only hides the table: over the artist list, it would swallow the
                    // clicks that pick an artist.
                    ZStack {
                        #if canImport(AppKitBackend)
                        if let id = navigation.playlistID, let playlist = library.playlists.first(where: { $0.id == id }) {
                            PlaylistPage(playlist: playlist, rows: cachedTableRows ?? [],
                                hidingSearch: pane.search(search, hiding: cachedTableRows), artworkFolder: library.artworkFolder,
                                playlists: library.playlists, revision: subscriptionRevision,
                                onPlay: { startPlayback($0, displayed: $1, library: library) },
                                onToggleFavorite: { ids, favorite in setFavorite(favorite, ids: ids) },
                                onAddToPlaylist: addTracksToPlaylist, onRemoveFromPlaylist: removeTracksFromPlaylist,
                                onReorder: { reorderPlaylistTracks($0, to: $1) },
                                onSelection: { navigation.select(songs: $0) },
                                onChangeCover: { pickCoverImage(forPlaylistID: id) },
                                onRename: { renamePlaylist(id, to: $0) })
                        } else {
                            standardTrackTable(library, rows: cachedTableRows, pane: pane)
                        }
                        #else
                        standardTrackTable(library, rows: cachedTableRows, pane: pane)
                        #endif

                        if page.isAlbumGrid && navigation.album == nil {
                            GridPage(section: .albums, items: gridAlbums(library), artworkFolder: library.artworkFolder, query: search,
                                     artworkSizes: gridArtworkSizes, store: portableLibrary?.store,
                                     action: .expand(onSelect: { navigation.open(album: $0) },
                                                     onPlay: { row, rows in startPlayback(row, displayed: rows, library: library) }),
                                     onToggleFavorite: { ids, favorite in setFavorite(favorite, ids: ids) },
                                     onArtworkSizesChange: { gridArtworkSizes = $0 })
                        }
                        if page == .allPlaylists {
                            GridPage(section: .playlists, items: playlistGridItems(library), artworkFolder: library.artworkFolder, query: search,
                                     artworkSizes: gridArtworkSizes, store: portableLibrary?.store,
                                     action: .expand(onSelect: { openPlaylistGridItem($0, library: library) },
                                                     onPlay: { row, rows in startPlayback(row, displayed: rows, library: library) }),
                                     onArtworkSizesChange: { gridArtworkSizes = $0 })
                        }
                        ForEach(ipods, id: \.id) { device in
                            RetainedPage(active: page == .device(device.id)) {
                            DeviceView(device: device, library: library, libraryTracks: session.loaded?.cache.tracks ?? [], revision: contentRevision, isBusy: busyDevices.contains(device.id),
                                isImporting: model.deviceImport.running.contains(device.id),
                                onEject: { eject(.device(device.id)) },
                                onSync: { syncDevice(device) },
                                onRename: { name in
                                    ConnectedDeviceTitles.names[device.id] = name
                                    contentRevision += 1
                                },
                                onImportSongs: { tracks in
                                    model.deviceImport.start(tracks, from: device)
                                },
                                onPlayTrack: { row, rows, artworkFolder in
                                    playDeviceTrack(row, displayed: rows, artworkFolder: artworkFolder, deviceID: device.id)
                                },
                                onContentsChanged: {
                                    DevicePageCache.shared.invalidate(device)
                                    contentRevision += 1
                                })
                                #if canImport(AppKitBackend)
                                .background(DevicePageBackground())
                                #else
                                .background(WindowBackground())
                                #endif
                            }
                        }
                        if let browse = library.browse(for: page),
                           let group = artistSelection.group(library, index: browse, selected: navigation.selectedGroups) {
                            ArtistDetail(artist: group.artist, albums: group.albums, artworkFolder: library.artworkFolder,
                                playlists: library.playlists,
                                devices: ipods.map(\.id), isBusy: { busyDevices.contains($0) },
                                onSend: { ids, device in _ = MusicTransfer.shared.onDrop(ids, device) },
                                onAddToPlaylist: addTracksToPlaylist,
                                onChoosePhoto: {
                                    if let name = group.photoArtist { chooseArtistPhoto(name) }
                                }, query: search.trimmingCharacters(in: .whitespaces), allowsPhotoSelection: group.photoArtist != nil,
                                onPlay: { row, displayed in
                                    startPlayback(row, displayed: displayed, library: library)
                                }, onToggleFavorite: { ids, favorite in setFavorite(favorite, ids: ids) })
                        }
                        if page == .photos {
                            PhotosView(store: portableLibrary?.store, devices: ipods.filter(\.generation.supportsPhotos).map(\.id),
                                isBusy: { busyDevices.contains($0) },
                                onSync: { name in
                                    guard let device = ipod(named: name), let loaded = portableLibrary else { return }
                                    MusicTransfer.shared.enqueuePhotos(device: device, loaded: loaded, selection: PhotoChoices.shared.selection)
                                },
                                onAddFolder: { await addSource(kind: SourceKind.photos.rawValue, folder: $0) },
                                onRemoveFolder: { await removeSource(id: $0) })
                        }
                        if page == .games {
                            GamesView(store: portableLibrary?.store, query: search, artworkSizes: gridArtworkSizes,
                                onArtworkSizesChange: { gridArtworkSizes = $0 },
                                onAddFolder: { await addSource(kind: SourceKind.games.rawValue, folder: $0) },
                                onRemoveFolder: { await removeSource(id: $0) })
                        }
                        if page.media == .podcasts && addingPodcast {
                            PodcastAddPanel(onSubscribed: { navigation.open(podcastShow: $0); addingPodcast = false }, onClose: { addingPodcast = false })
                        }
                        if case .device = page {
                            if case .device(let id) = page, ipod(named: id) == nil, let cover = pane.cover {
                                EmptyState(cover)
                            }
                        } else if let cover = pane.cover, !Self.pageDrawsOwnEmptyState(page) {
                            EmptyState(cover)
                        }
                    }
                    }
                }
                #if canImport(AppKitBackend)
                // No status bar on the Mac: messages go to the player LCD, which also shows transfer
                // progress and its cancel button.
                Color.clear.frame(width: 0, height: 0)
                    .onChange(of: transferStatus) {
                        guard !ipods.contains(where: { MusicTransfer.shared.isRunning($0) }) else { return }
                        PlayerActivityController.shared.notice(transferStatus)
                    }
                #else
                HStack {
                    Text(scanning ? "Checking music folders…" : transferStatus).font(.system(size: 12))
                    Spacer()
                    if let device = ipods.first(where: { MusicTransfer.shared.isRunning($0) }) {
                        Button("Cancel Transfer") { MusicTransfer.shared.cancel(device) }
                    }
                }.padding(8)
                #endif
                }
                #if canImport(AppKitBackend)
                // The content makes room for the sidebar, which fills the panel's left side.
                .padding(.leading, !nativeSplitProbe && sidebarOpen && !navigation.isDevicePage ? sidebarPoints : 0)
                .background(navigation.isDevicePage ? AnyView(DevicePageBackground()) : AnyView(WindowBackground()))
                // The split view's container mask rounds the corners in native mode.
                .cornerRadius(nativeSplitProbe ? 0 : floatingPanelRadius)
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

    private func standardTrackTable(_ library: Library, rows: [TrackRow]?, pane: DetailPane) -> some View {
        TrackTable(rows: rows, isActive: pane.tableActive,
onPlay: { row, displayed in startPlayback(row, displayed: displayed, library: library) },
                                   artworkFolder: library.artworkFolder,
                                   playlists: page.media == .videos ? library.videoPlaylists : library.playlists,
                                   onAddToPlaylist: page.media == .videos ? addVideosToPlaylist : addTracksToPlaylist,
                                   currentPlaylistID: page.media == .videos ? navigation.videoPlaylistID : navigation.playlistID,
                                   onRemoveFromPlaylist: page.media == .videos ? removeVideosFromPlaylist : removeTracksFromPlaylist,
                                   onReorderPlaylist: page.media == .videos ? nil : { ids, row in reorderPlaylistTracks(ids, to: row) },
                                   onSelectionChange: { ids in
                                       guard page == .favorites || page == .music || page == .recentMusic || navigation.playlistID != nil else { return }
                                       navigation.select(songs: ids)
                                   },
                                   // Artists draws over the Songs table, which keeps its rows and place underneath.
                                   viewKey: "\(page == .artists ? .music : page)", sortScope: page == .recentMusic ? "recent" : "",
                                   listKind: pane.listKind,
                                   onToggleFavorite: showsFavoriteIcon ? { ids, favorite in setFavorite(favorite, ids: ids) } : nil,
                                   subscriptionPlaylistID: navigation.playlistID.flatMap { SubscriptionController.shared.subscription(forPlaylistID: $0) != nil ? $0 : nil },
                                   subscriptionStates: navigation.playlistID.map { SubscriptionController.shared.statusStates(forPlaylistID: $0) } ?? [:],
                                   subscriptionRevision: subscriptionRevision,
                                   onRetrySubscribedTrack: { playlistID, trackKey in
                                       SubscriptionController.shared.retryTrack(playlistID: playlistID, trackKey: trackKey)
                                   })
    }

    /// Always the same view type, with only its strings and controls changing: swapping the
    /// whole header made SwiftCrossUI re-add every sibling, the table included.
    private func header(_ library: Library) -> some View {
        let title: String
        let subtitle: String
        switch page {
        case .music:
            title = "Songs"
            subtitle = songCount(library.allRows.count)
        case .artists:
            title = "Artists"
            subtitle = "\(library.artists.count) artists"
        case .favorites:
            title = "Favorites"
            subtitle = songCount(library.favoriteRows.count)
        case .recentMusic:
            title = "Recently Added"
            subtitle = songCount(library.recentRows.count)
        case .albums, .soundtracks, .classical:
            let albums = gridAlbums(library)
            let album = albums.first { $0.id == navigation.album }
            title = album?.title ?? page.title
            subtitle = album.map { "\($0.artist) · \(songCount($0.rows.count))" } ?? "\(albums.count) albums"
        case .playlist(let id):
            title = library.playlists.first { $0.id == id }?.name ?? "Playlist"
            if let sub = SubscriptionController.shared.subscription(forPlaylistID: id) {
                let owner = sub.owner?.trimmingCharacters(in: .whitespacesAndNewlines)
                let ownerPart = (owner?.isEmpty == false) ? "by \(owner!)" : nil
                subtitle = [ownerPart, songCount(sub.tracks.count)].compactMap { $0 }.joined(separator: " · ")
            } else {
                subtitle = songCount(library.rowsByPlaylist[id]?.count ?? 0)
            }
        case .videos:
            title = "Videos"
            subtitle = videoCount(library.videoRows.count)
        case .movies:
            title = "Movies"
            subtitle = videoCount(library.videoRowsByCategory[.movie]?.count ?? 0)
        case .tvShows:
            title = "TV Shows"
            subtitle = videoCount(library.videoRowsByCategory[.tvShow]?.count ?? 0)
        case .webVideos:
            title = "Web Videos"
            subtitle = videoCount(library.videoRowsByCategory[.webVideo]?.count ?? 0)
        case .musicVideos:
            title = "Music Videos"
            subtitle = videoCount(library.videoRowsByCategory[.musicVideo]?.count ?? 0)
        case .videoPlaylist(let id):
            title = library.videoPlaylists.first { $0.id == id }?.name ?? "Video Playlist"
            subtitle = videoCount(library.rowsByVideoPlaylist[id]?.count ?? 0)
        case .audiobooks:
            title = "Audiobooks"
            let count = audiobooks.count
            subtitle = count == 0 ? "" : "\(count) book\(count == 1 ? "" : "s")"
        case .podcasts:
            title = "Podcasts"
            let count = PodcastController.shared.shows.count
            subtitle = count == 0 ? "" : "\(count) podcast\(count == 1 ? "" : "s")"
        default:
            title = page.title
            subtitle = ""
        }
        return DetailHeader(title: title, subtitle: subtitle) {
            if page == .music || page == .artists || page == .recentMusic || page.isAlbumGrid || page.albumShelf != nil || page == .favorites {
                ToolbarButton(icon: "plus") { Task { await configureMusic() } }
                ToolbarButton(icon: "arrow.clockwise") { Task { await loadPortable(refresh: true) } }
                if page.isAlbumGrid && navigation.album != nil {
                    Button("All \(page.title)") { navigation.open(album: nil) }.titleBarControl()
                }
                if page == .allPlaylists && navigation.playlistFolder != nil {
                    Button("All Playlists") { navigation.open(playlistFolder: nil) }.titleBarControl()
                }
            } else if page.media == .podcasts {
                ToolbarButton(icon: "plus") { addingPodcast.toggle() }
                ToolbarButton(icon: "arrow.clockwise") { Task { await PodcastController.shared.refreshAll() } }
            } else if case .videoPlaylist(let id) = page {
                #if canImport(AppKitBackend)
                Button("Rename…") { renameVideoPlaylist(id) }.titleBarControl()
                Button("Delete…") { deleteVideoPlaylist(id) }.titleBarControl()
                #endif
            } else if page == .audiobooks {
                ToolbarButton(icon: "plus") { Task { await configureAudiobooks() } }
                ToolbarButton(icon: "arrow.clockwise") { Task { await loadPortable(refresh: true) } }
            } else if case .device(let id) = page, let device = ipod(named: id) {
                ToolbarButton(icon: "arrow.clockwise") {
                    DevicePageCache.shared.invalidate(device)
                    contentRevision += 1
                }
            }
            SearchField(prompt: "Search", text: $search)
        }
    }

    /// The detail pane's decision for the current page (`DetailPane`).
    private func detailPane(_ library: Library) -> DetailPane {
        DetailPane(page: page, library: library, selectedAlbumID: navigation.album,
                   albums: gridAlbums(library), addingPodcast: addingPodcast,
                   noPodcasts: PodcastController.shared.shows.isEmpty,
                   podcastRows: { podcastRows.rows(for: currentShow, revision: PodcastController.shared.contentRevision) },
                   recentPodcastRows: { podcastRows.recentRows(shows: PodcastController.shared.shows, revision: PodcastController.shared.contentRevision) },
                   audiobookRows: audiobookRows, scanning: scanning,
                   artistSelected: library.browse(for: page).flatMap { artistSelection.group(library, index: $0, selected: navigation.selectedGroups) } != nil,
                   favoriteIcon: ListAppearance.shared.favoriteIcon.rawValue,
                   subscribedRows: { SubscriptionController.shared.rows(for: $0, library: library) },
                   isSubscribed: { SubscriptionController.shared.subscription(forPlaylistID: $0) != nil },
                   subscriptionIsEmpty: { SubscriptionController.shared.subscription(forPlaylistID: $0)?.tracks.isEmpty == true })
    }
    private func trackTableActive(_ library: Library) -> Bool { detailPane(library).tableActive }
    func tableRows(_ library: Library) -> [TrackRow]? { detailPane(library).rows.map(filtered) }

    /// On the Mac, a playlist's page draws its empty state itself, under its header.
    static func pageDrawsOwnEmptyState(_ page: SidebarItem) -> Bool {
        #if canImport(AppKitBackend)
        if case .playlist = page { return true }
        #endif
        return false
    }

    private func filtered(_ rows: [TrackRow]) -> [TrackRow] {
        searchCache.filter(rows, query: search.trimmingCharacters(in: .whitespaces))
    }
}
