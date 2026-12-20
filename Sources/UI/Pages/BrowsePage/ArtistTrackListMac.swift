#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import Foundation
import MacTheme
import SwiftCrossUI

/// The "By Artist" page: sticky artist heading with circular controls at the top, soft
/// gradient fade into a virtualized two-column album + card song list with responsive cover sizing.
struct ArtistTrackList: NSViewRepresentable {
    var controls: BrowseControls
    var artistID: String = ""
    var artistTitle: String = ""
    var artistTrackCount: Int = 0
    var albums: [AlbumInfo]
    var artworkFolder: URL?
    var playlists: [PlaylistInfo] = []
    var showArtistInAlbumHeader = false
    var allowsPhotoSelection = false
    var query: String
    var devices: [String]
    var busyDevices: Set<String>
    var onSend: ([String], String) -> Void
    var onAddToPlaylist: ([String], String) -> Void = { _, _ in }
    var onChoosePhoto: () -> Void = {}
    var onPlay: (TrackRow, [TrackRow]) -> Void = { _, _ in }
    /// nil hides the favorite icon.
    var onToggleFavorite: (([String], Bool) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> ArtistPageHostView {
        let table = ArtistQueueTable()
        let c = context.coordinator
        table.artistCoordinator = c
        c.table = table
        c.isFavorite = { AppModel.shared.appearance.isFavorite($0) }
        c.onEnqueue = { AppModel.shared.playback.enqueue($0, covers: $1, next: false) }
        c.playbackState = { (AppModel.shared.playback.track?.id, AppModel.shared.playback.playing) }
        c.onTogglePlayback = { AppModel.shared.playback.toggle(ifCurrentIn: $0) }
        AppModel.shared.appearance.didChange.observe(c) { [weak c] in
            c?.reloadVisibleSongs()
        }
        AppModel.shared.playback.didChange.observe(table) { [weak table] in
            table?.refreshPlaybackStates()
        }
        table.headerView = nil
        if #available(macOS 11, *) { table.style = .plain }
        table.backgroundColor = .clear
        table.usesAlternatingRowBackgroundColors = false
        table.intercellSpacing = .zero
        table.wantsLayer = true
        table.allowsMultipleSelection = true
        table.setDraggingSourceOperationMask(.copy, forLocal: true)
        let column = NSTableColumn(identifier: .init("song"))
        column.resizingMask = .autoresizingMask
        column.minWidth = 0
        column.maxWidth = .greatestFiniteMagnitude
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.target = context.coordinator
        table.doubleAction = #selector(Coordinator.playSelected(_:))
        table.registerForDraggedTypes([.string, .fileURL])

        let scroll = ArtistScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        scroll.contentView.wantsLayer = true
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: ArtistLayoutMetrics.scrollTopInset, left: 0, bottom: 0, right: 0)
        scroll.scrollerInsets = .init()
        let host = ArtistPageHostView(scroll: scroll)
        table.observeScroll(scroll, host: host)
        return host
    }

    func updateNSView(_ host: ArtistPageHostView, context: Context) {
        let scroll = host.scroll
        let c = context.coordinator
        defer { NativePlaybackReveal.applyArtist(c) }
        host.header.updateBrowse(controls)
        let artistChanged = c.artistID != artistID
        let albumsChanged = !c.albums.sameStorage(as: albums)
        let changedRows = artistChanged
            || c.artistTitle != artistTitle
            || c.artistTrackCount != artistTrackCount
            || albumsChanged
            || c.query != query
            || c.artworkFolder != artworkFolder
            || c.showArtistInAlbumHeader != showArtistInAlbumHeader
        let changedFavorites = (c.onToggleFavorite == nil) != (onToggleFavorite == nil)
        let changedControls = c.devices != devices
            || c.busyDevices != busyDevices
            || c.playlists.map(\.id) != playlists.map(\.id)
            || c.allowsPhotoSelection != allowsPhotoSelection
        c.artistID = artistID
        c.artistTitle = artistTitle
        c.artistTrackCount = artistTrackCount
        c.showArtistInAlbumHeader = showArtistInAlbumHeader
        c.allowsPhotoSelection = allowsPhotoSelection
        c.devices = devices
        c.busyDevices = busyDevices
        c.playlists = playlists
        c.onSend = onSend
        c.onAddToPlaylist = onAddToPlaylist
        c.onChoosePhoto = onChoosePhoto
        c.onPlay = onPlay
        c.onToggleFavorite = onToggleFavorite
        c.coverRows = controls.wholeRows
        guard changedRows || changedFavorites || changedControls else { return }
        if !changedRows && !changedControls && changedFavorites { c.reloadVisibleSongs(); return }

        let table = scroll.documentView as? ArtistQueueTable
        // Same artist, same albums (a favourite or a tag changed): the reader stays where they were.
        let keepsPlace = ArtistScrollPolicy.keepsPlace(sameArtist: !artistChanged, oldAlbums: c.albums.map(\.id), newAlbums: albums.map(\.id))
        let keptOrigin = scroll.contentView.bounds.origin
        let tableWidth = table?.bounds.width ?? host.bounds.width
        let selected = artistChanged ? [] : table.map { Set(c.selectedSongIDs($0)) } ?? []
        if changedRows {
            c.albums = albums
            c.artworkFolder = artworkFolder
            c.query = query
            c.rebuildEntries(tableWidth: tableWidth)
        }
        let allTracks = c.songs.tracks
        let allIDs = allTracks.map(\.id)
        host.header.configure(
            title: artistTitle,
            summary: c.songs.summary,
            hasPlayableTracks: allTracks.contains { $0.path != nil },
            allowsPhotoSelection: allowsPhotoSelection,
            devices: devices,
            busy: busyDevices,
            onPlay: { [weak c] in
                guard let c else { return }
                playTracksInOrder(allTracks, onPlay: c.onPlay)
            },
            onShuffle: { [weak c] in
                guard let c else { return }
                shuffleTracks(allTracks, onPlay: c.onPlay)
            },
            onEnqueue: { [weak c] in
                guard let c else { return }
                c.onEnqueue(allTracks, c.artworkFolder)
            },
            onChoosePhoto: { [weak c] in c?.onChoosePhoto() },
            onSend: { [weak c] device in c?.onSend(allIDs, device) }
        )
        host.header.contentWidth = scroll.contentView.bounds.width
        host.header.needsLayout = true

        if let table {
            if changedRows { table.resetAlbumPanels() }
            table.reloadData()
            if changedRows { table.resetScrollReveal() }
            let kept = c.songs.reselect(selected)
            if kept.isEmpty { table.deselectAll(nil) } else { table.selectRowIndexes(kept, byExtendingSelection: false) }
            if !keepsPlace {
                scroll.contentView.scroll(to: NSPoint(x: 0, y: -scroll.contentInsets.top))
                scroll.reflectScrolledClipView(scroll.contentView)
            } else if scroll.contentView.bounds.origin != keptOrigin {
                scroll.contentView.scroll(to: keptOrigin)
                scroll.reflectScrolledClipView(scroll.contentView)
            }
            host.syncClipMask()
            table.syncVisibleAlbumPanels()
            table.refreshPlaybackStates()
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ArtistPageHostView, context: Context) -> ViewSize {
        ViewSize(proposal.width ?? ArtistLayoutMetrics.defaultWidth, proposal.height ?? ArtistLayoutMetrics.defaultHeight)
    }
}
#endif
