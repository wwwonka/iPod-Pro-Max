#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import Foundation
import SwiftCrossUI

enum ArtistLayoutMetrics {
    static let leftMargin: CGFloat = 36
    static let minCoverSide: CGFloat = 160
    static let maxCoverSide: CGFloat = 260
    static let columnGap: CGFloat = 28
    static let rightMargin: CGFloat = 36
    static let stickyHeaderHeight: CGFloat = 92
    static let scrollFadeStartY: CGFloat = 78
    static let scrollFadeEndY: CGFloat = 116
    static let scrollTopInset: CGFloat = 116
    static let albumHeaderHeight: CGFloat = 54
    static let songHeight: CGFloat = 38
    static let coverFooterGap: CGFloat = 8
    static let footerHeight: CGFloat = 32
    static let albumSpacing: CGFloat = 64
    static let cardRadius: CGFloat = 5

    static func coverSide(for tableWidth: CGFloat) -> CGFloat {
        guard tableWidth > 0 else { return minCoverSide }
        let usable = max(0, tableWidth - leftMargin - rightMargin - columnGap)
        return min(maxCoverSide, max(minCoverSide, (usable * 0.30).rounded()))
    }

    static func trackColumnLeft(for tableWidth: CGFloat) -> CGFloat {
        leftMargin + coverSide(for: tableWidth) + columnGap
    }

    static func minCoverBlockHeight(for tableWidth: CGFloat) -> CGFloat {
        coverSide(for: tableWidth) + coverFooterGap + footerHeight + 8
    }
}

@MainActor func uppercaseAlbumSummary(_ count: Int, durationMs: Int) -> String {
    let songs = songCount(count).uppercased()
    guard let time = formattedAlbumDuration(durationMs: durationMs, fullUnits: false)?.uppercased() else {
        return songs
    }
    return "\(songs), \(time)"
}

/// The "By Artist" page: sticky artist heading with circular controls at the top, soft
/// gradient fade into a virtualized two-column album + card song list with responsive cover sizing.
struct ArtistTrackList: NSViewRepresentable {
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
        table.artistCoordinator = context.coordinator
        context.coordinator.table = table
        ListAppearance.shared.observe(context.coordinator) { [weak coordinator = context.coordinator] in
            coordinator?.reloadVisibleSongs()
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
        let artistChanged = c.artistID != artistID
        let changedRows = artistChanged
            || c.artistTitle != artistTitle
            || c.artistTrackCount != artistTrackCount
            || !c.albums.sameStorage(as: albums)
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
        guard changedRows || changedFavorites || changedControls else { return }
        if !changedRows && !changedControls && changedFavorites { c.reloadVisibleSongs(); return }

        let table = scroll.documentView as? ArtistQueueTable
        let tableWidth = table?.bounds.width ?? host.bounds.width
        let selected = artistChanged ? [] : table.map { Set(c.selectedSongIDs($0)) } ?? []
        if changedRows {
            let sameAlbums = c.albums.sameStorage(as: albums)
            c.albums = albums
            c.artworkFolder = artworkFolder
            c.query = query
            c.rebuildEntries(sameAlbums: sameAlbums, tableWidth: tableWidth)
        }
        let allTracks = c.albumSections.flatMap { $0.album.rows }
        let allIDs = allTracks.map(\.id)
        let summary = "\(c.albumSections.count) ALBUM\(c.albumSections.count == 1 ? "" : "S"), \(songCount(allTracks.count).uppercased())"
        host.header.configure(
            title: artistTitle,
            summary: summary,
            hasPlayableTracks: allTracks.contains { $0.path != nil },
            allowsPhotoSelection: allowsPhotoSelection,
            devices: devices,
            busy: busyDevices,
            onPlay: { [weak c] in
                guard let c else { return }
                playTracksInOrder(allTracks, artworkFolder: c.artworkFolder, onPlay: c.onPlay)
            },
            onShuffle: { [weak c] in
                guard let c else { return }
                shuffleTracks(allTracks, artworkFolder: c.artworkFolder, onPlay: c.onPlay)
            },
            onEnqueue: { [weak c] in
                guard let c else { return }
                PlaybackController.shared.artworkFolder = c.artworkFolder
                PlaybackController.shared.enqueue(allTracks, next: false)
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
            let kept = IndexSet(c.entries.indices.filter { if case .song(let song) = c.entries[$0] { selected.contains(song.id) } else { false } })
            if kept.isEmpty { table.deselectAll(nil) } else { table.selectRowIndexes(kept, byExtendingSelection: false) }
            if artistChanged {
                scroll.contentView.scroll(to: NSPoint(x: 0, y: -scroll.contentInsets.top))
                scroll.reflectScrolledClipView(scroll.contentView)
            }
            host.syncClipMask()
            table.syncVisibleAlbumPanels()
            table.refreshPlaybackStates()
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ArtistPageHostView, context: Context) -> ViewSize {
        ViewSize(proposal.width ?? 600, proposal.height ?? 400)
    }
}
#endif
