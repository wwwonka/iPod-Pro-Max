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
        if let library, let pane = model.shown.pane {
            // Opaque: on Windows the window itself is translucent, for the sidebar.
            VStack(spacing: 0) {
                // The iPod scroll view reaches behind the unified toolbar. Its native content inset
                // keeps the resting content below it, while rubber-band overscroll can fill it.
                if !navigation.isDevicePage {
                    header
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
                                   onAddToPlaylist: { session.addTracks($0, toPlaylist: $1) },
                                   onChoosePhoto: page == .artists ? { chooseArtistPhoto($0) } : nil,
                                   onPlay: { model.play($0, in: $1) },
                                   selection: pickedGroups)
                            .frame(width: Int(listWidth(listWidthKey, default: 250)))
                        columnEdge(width: listWidth(listWidthKey, default: 250)) { setListWidth($0, page: listWidthKey) }
                    }
                    if page == .podcasts && !model.podcasts.shows.isEmpty {
                        PodcastShowList(selectedID: Binding(get: { model.shown.podcast?.id }, set: { navigation.open(podcastShow: $0) }))
                            .frame(width: Int(listWidth("podcasts", default: 260)))
                        columnEdge(width: listWidth("podcasts", default: 260)) { setListWidth($0, page: "podcasts") }
                    }
                    VStack(spacing: 0) {
                    if page.isAlbumGrid, let album = model.shown.openAlbum {
                        MusicAlbumHeader(album: album, artworkFolder: library.artworkFolder,
                            onPlay: { if let first = album.rows.first(where: { $0.path != nil }) {
                                model.play(first, in: album.rows)
                            } })
                        Divider()
                    }
                    if page == .podcasts, !navigation.isAddingPodcast, let show = model.shown.podcast {
                        PodcastShowHeader(show: show, devices: devices.all.filter(\.supportsPodcasts).map(\.id),
                            isBusy: { devices.busy.contains($0) },
                            onSync: { devices.sendPodcasts(to: $0) },
                            onUnsubscribe: { model.podcasts.unsubscribe(showID: show.id); navigation.open(podcastShow: nil) })
                        Divider()
                    }
                    #if !canImport(AppKitBackend)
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
                    // The cover only hides the table: over the artist list, it would swallow the
                    // clicks that pick an artist.
                    ZStack {
                        #if canImport(AppKitBackend)
                        if let id = navigation.playlistID, let playlist = library.playlists.first(where: { $0.id == id }) {
                            PlaylistPage(playlist: playlist, rows: cachedTableRows ?? [],
                                hidingSearch: pane.search(search, hiding: cachedTableRows), artworkFolder: library.artworkFolder,
                                playlists: library.playlists, revision: subscriptions.playlists.revision,
                                onPlay: { model.play($0, in: $1) },
                                onToggleFavorite: { session.setFavorite($1, ids: $0) },
                                onAddToPlaylist: { session.addTracks($0, toPlaylist: $1) }, onRemoveFromPlaylist: { session.removeTracks($0, fromPlaylist: $1) },
                                onReorder: { session.reorderTracks($0, to: $1, inPlaylist: id) },
                                onSelection: { navigation.select(songs: $0) },
                                onChangeCover: { pickCoverImage(forPlaylistID: id) },
                                onRename: { session.renamePlaylist(id, to: $0) })
                        } else {
                            standardTrackTable(library, rows: cachedTableRows, pane: pane)
                        }
                        #else
                        standardTrackTable(library, rows: cachedTableRows, pane: pane)
                        #endif

                        if page.isAlbumGrid && navigation.album == nil {
                            GridPage(section: .albums, items: model.shown.albums, artworkFolder: library.artworkFolder, query: search,
                                     artworkSizes: gridArtworkSizes, store: portableLibrary?.store,
                                     action: .expand(onSelect: { navigation.open(album: $0) },
                                                     onPlay: { model.play($0, in: $1) }),
                                     onToggleFavorite: { session.setFavorite($1, ids: $0) },
                                     onArtworkSizesChange: { gridArtworkSizes = $0 })
                        }
                        if page == .allPlaylists {
                            GridPage(section: .playlists, items: model.shown.playlists, artworkFolder: library.artworkFolder, query: search,
                                     artworkSizes: gridArtworkSizes, store: portableLibrary?.store,
                                     action: .expand(onSelect: { navigation.open(gridPlaylist: $0) },
                                                     onPlay: { model.play($0, in: $1) }),
                                     onArtworkSizesChange: { gridArtworkSizes = $0 })
                        }
                        ForEach(devices.all, id: \.id) { device in
                            RetainedPage(active: page == .device(device.id)) {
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
                        if let group = model.shown.artists {
                            ArtistDetail(artist: group.artist, albums: group.albums, artworkFolder: library.artworkFolder,
                                playlists: library.playlists,
                                devices: devices.ids, isBusy: { devices.busy.contains($0) },
                                onSend: { devices.send($0, to: $1) },
                                onAddToPlaylist: { session.addTracks($0, toPlaylist: $1) },
                                onChoosePhoto: {
                                    if let name = group.photoArtist { chooseArtistPhoto(name) }
                                }, query: search.trimmingCharacters(in: .whitespaces), allowsPhotoSelection: group.photoArtist != nil,
                                onPlay: { row, displayed in
                                    model.play(row, in: displayed)
                                }, onToggleFavorite: { session.setFavorite($1, ids: $0) })
                        }
                        if page == .photos {
                            PhotosView(store: portableLibrary?.store, devices: devices.all.filter(\.generation.supportsPhotos).map(\.id),
                                isBusy: { devices.busy.contains($0) },
                                onSync: { devices.sendPhotos(to: $0) },
                                onAddFolder: { await model.sources.add(.photos, folder: $0) },
                                onRemoveFolder: { await model.sources.remove($0) })
                        }
                        if page == .games {
                            GamesView(store: portableLibrary?.store, query: search, artworkSizes: gridArtworkSizes,
                                onArtworkSizesChange: { gridArtworkSizes = $0 },
                                onAddFolder: { await model.sources.add(.games, folder: $0) },
                                onRemoveFolder: { await model.sources.remove($0) })
                        }
                        if page.media == .podcasts && navigation.isAddingPodcast {
                            PodcastAddPanel(onSubscribed: { navigation.open(podcastShow: $0); navigation.isAddingPodcast = false }, onClose: { navigation.isAddingPodcast = false })
                        }
                        if case .device = page {
                            if devices.shown == nil, let cover = pane.cover {
                                EmptyState(cover)
                            }
                        } else if let cover = pane.cover, !Self.pageDrawsOwnEmptyState(page) {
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
        let videos = page.media == .videos
        return TrackTable(
            rows: rows, isActive: pane.tableActive,
            onPlay: { model.play($0, in: $1) },
            artworkFolder: library.artworkFolder,
            playlists: videos ? library.videoPlaylists : library.playlists,
            onAddToPlaylist: { videos ? session.addVideos($0, toPlaylist: $1) : session.addTracks($0, toPlaylist: $1) },
            currentPlaylistID: videos ? navigation.videoPlaylistID : navigation.playlistID,
            onRemoveFromPlaylist: { videos ? session.removeVideos($0, fromPlaylist: $1) : session.removeTracks($0, fromPlaylist: $1) },
            onReorderPlaylist: videos ? nil : { ids, row in
                if let playlist = navigation.playlistID { session.reorderTracks(ids, to: row, inPlaylist: playlist) }
            },
            onSelectionChange: { if page.remembersPickedSongs { navigation.select(songs: $0) } },
            // Artists draws over the Songs table, which keeps its rows and place underneath.
            viewKey: "\(page == .artists ? .music : page)", sortScope: page == .recentMusic ? "recent" : "",
            listKind: pane.listKind,
            onToggleFavorite: page.listsSongs ? { session.setFavorite($1, ids: $0) } : nil,
            subscriptionPlaylistID: navigation.playlistID.flatMap { subscriptions.playlists[$0] != nil ? $0 : nil },
            subscriptionStates: navigation.playlistID.map { subscriptions.playlists.songStates(of: $0) } ?? [:],
            subscriptionRevision: subscriptions.playlists.revision,
            onRetrySubscribedTrack: { subscriptions.retry(song: $1, in: $0) })
    }

    /// Always the same view type, with only its strings and controls changing: swapping the
    /// whole header made SwiftCrossUI re-add every sibling, the table included.
    private var header: some View {
        let title = model.shown.title
        return DetailHeader(title: title?.title ?? "", subtitle: title?.subtitle ?? "") {
            if page == .music || page == .artists || page == .recentMusic || page.isAlbumGrid || page.albumShelf != nil || page == .favorites {
                ToolbarButton(icon: "plus") { Task { await configureMusic() } }
                ToolbarButton(icon: "arrow.clockwise") { Task { await model.sources.open(refresh: true) } }
                if page.isAlbumGrid && navigation.album != nil {
                    Button("All \(page.title)") { navigation.open(album: nil) }.titleBarControl()
                }
                if page == .allPlaylists && navigation.playlistFolder != nil {
                    Button("All Playlists") { navigation.open(playlistFolder: nil) }.titleBarControl()
                }
            } else if page.media == .podcasts {
                ToolbarButton(icon: "plus") { navigation.isAddingPodcast.toggle() }
                ToolbarButton(icon: "arrow.clockwise") { Task { await model.podcasts.refreshAll() } }
            } else if case .videoPlaylist(let id) = page {
                #if canImport(AppKitBackend)
                Button("Rename…") { model.playlists.renameVideoPlaylist(id) }.titleBarControl()
                Button("Delete…") { model.playlists.deleteVideoPlaylist(id) }.titleBarControl()
                #endif
            } else if page == .audiobooks {
                ToolbarButton(icon: "plus") { Task { await configureAudiobooks() } }
                ToolbarButton(icon: "arrow.clockwise") { Task { await model.sources.open(refresh: true) } }
            } else if let device = devices.shown {
                ToolbarButton(icon: "arrow.clockwise") { devices.contentsChanged(device) }
            }
            SearchField(prompt: "Search", text: $search)
        }
    }

    /// On the Mac, a playlist's page draws its empty state itself, under its header.
    static func pageDrawsOwnEmptyState(_ page: SidebarItem) -> Bool {
        #if canImport(AppKitBackend)
        if case .playlist = page { return true }
        #endif
        return false
    }
}
