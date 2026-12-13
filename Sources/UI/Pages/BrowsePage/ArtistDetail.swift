import AppLogic
import Foundation
import SwiftCrossUI
#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
#endif

// The "By Artist" page: artist heading with circular Play/Shuffle/More controls, summary bar,
// then two-column album blocks (cover + summary on left, album header & card track list on right).

/// "12 songs, 48 min", "1 hr 5 min", or "12 songs" when duration is 0 minutes.
private func songsSummary(count: Int, durationMs: Int) -> String {
    let songs = songCount(count)
    guard let time = formattedAlbumDuration(durationMs: durationMs, fullUnits: false) else {
        return songs
    }
    return "\(songs), \(time)"
}

struct ArtistDetail: View {
    var artist: NamedGroup
    var albums: [AlbumInfo]
    var artworkFolder: URL?
    var playlists: [PlaylistInfo] = []
    /// Names of the connected iPods.
    var devices: [String]
    var isBusy: (String) -> Bool
    var onSend: ([String], String) -> Void
    var onAddToPlaylist: ([String], String) -> Void = { _, _ in }
    var onChoosePhoto: () -> Void
    var query: String
    var allowsPhotoSelection = true
    var onPlay: (TrackRow, [TrackRow]) -> Void = { _, _ in }
    /// nil hides the favorite icon.
    var onToggleFavorite: (([String], Bool) -> Void)?

    @State private var rowsCache = ArtistRowsCache()

    private var allIDs: [String] { albums.flatMap { $0.rows.map(\.id) } }
    private var allTracks: [TrackRow] { albums.flatMap(\.rows) }

    var body: some View {
        VStack(spacing: 0) {
            #if canImport(AppKitBackend)
                ArtistTrackList(
                    artistID: artist.id,
                    artistTitle: artist.displayName ?? artist.id,
                    artistTrackCount: artist.count,
                    albums: albums,
                    artworkFolder: artworkFolder,
                    playlists: playlists,
                    showArtistInAlbumHeader: !allowsPhotoSelection,
                    allowsPhotoSelection: allowsPhotoSelection,
                    query: query,
                    devices: devices,
                    busyDevices: Set(devices.filter(isBusy)),
                    onSend: onSend,
                    onAddToPlaylist: onAddToPlaylist,
                    onChoosePhoto: onChoosePhoto,
                    onPlay: onPlay,
                    onToggleFavorite: onToggleFavorite
                )
            #else
                header.padding(.horizontal, 36).padding(.top, 18).padding(.bottom, 10)
                TrackTable(rows: rowsCache.rows(albums, query: query), onPlay: onPlay, artworkFolder: artworkFolder,
                           viewKey: "artist", onToggleFavorite: onToggleFavorite)
            #endif
        }
    }

    #if !canImport(AppKitBackend)
    private var header: some View {
        let countSummary = "\(albums.count) ALBUM\(albums.count == 1 ? "" : "S"), \(songCount(artist.count).uppercased())"
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                Text(artist.displayName ?? artist.id).font(.system(size: 28, weight: .bold)).lineLimit(2)
                Spacer()
                if allowsPhotoSelection { Button("Choose Photo…") { onChoosePhoto() } }
                SendButtons(devices: devices, isBusy: isBusy, onSend: { onSend(allIDs, $0) })
            }
            Divider()
            Text(countSummary)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(MacColor.secondaryText)
        }
    }
    #endif
}

/// One "Send to iPod" button per connected iPod.
private struct SendButtons: View {
    var devices: [String]
    var isBusy: (String) -> Bool
    var onSend: (String) -> Void

    var body: some View {
        ForEach(devices, id: \.self) { name in
            Button(devices.count > 1 ? "Send to \(name)" : "Send to iPod") { onSend(name) }
                .disabled(isBusy(name))
        }
    }
}

/// Reuse one flattened buffer so progress/photo updates preserve native table selection.
final class ArtistRowsCache: SwiftCrossUI.ObservableObject {
    private var albums: [AlbumInfo] = []
    private var cached: [TrackRow] = []
    private var query = ""
    private var keysAlbums: [AlbumInfo] = []
    private var flatRows: [TrackRow] = []
    private var foldedKeys: [String] = []
    func rows(_ albums: [AlbumInfo], query: String) -> [TrackRow] {
        let same = self.albums.sameStorage(as: albums)
        guard !same || self.query != query else { return cached }
        self.albums = albums
        self.query = query
        if !albums.sameStorage(as: keysAlbums) {
            flatRows = albums.flatMap(\.rows)
            foldedKeys = flatRows.map(FastSearch.rowKey)
            keysAlbums = albums
        }
        guard !query.isEmpty else {
            cached = flatRows
            return cached
        }
        let needle = FastSearch.fold(query)
        cached = flatRows.indices.compactMap { i in
            FastSearch.containsUTF8(foldedKeys[i], needle: needle) ? flatRows[i] : nil
        }
        return cached
    }
}

/// Album identity stays above the virtualized song list, like Music's album view.
struct MusicAlbumHeader: View {
    var album: AlbumInfo
    var artworkFolder: URL?
    var onPlay: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 24) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(Color(white: 0.5, opacity: 0.15))
                if let key = album.artworkKey, let folder = artworkFolder {
                    Thumbnail(url: folder.appendingPathComponent(key + ".jpg"), pixels: 320)
                } else {
                    Symbol(name: "music.note", size: 60, pointSize: 40, tint: .secondary)
                }
            }.frame(width: 160, height: 160).cornerRadius(8)
            VStack(alignment: .leading, spacing: 8) {
                Text(album.title).font(.system(size: 26, weight: .bold)).lineLimit(2)
                Text(album.artist).foregroundColor(MacColor.accent)
                Text([album.genre, album.year.isEmpty ? nil : album.year].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 12)).foregroundColor(MacColor.secondaryText)
                Text(songsSummary(count: album.rows.count, durationMs: album.durationMs))
                    .font(.system(size: 12)).foregroundColor(MacColor.secondaryText)
                Button("Play", action: onPlay).disabled(!album.rows.contains { $0.path != nil })
            }
            Spacer()
        }.padding(24)
    }
}
