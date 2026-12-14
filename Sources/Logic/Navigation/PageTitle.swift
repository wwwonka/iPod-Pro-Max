import Foundation
import SubscriptionKit

/// The title over a page, and how much there is in it.
public struct PageTitle: Equatable {
    public var title: String
    public var subtitle = ""

    /// `openAlbum`: the one shown instead of the grid. `subscription`: what the playlist shown follows.
    @MainActor
    init(of page: SidebarItem, in library: Library, albums: [AlbumInfo] = [], openAlbum: AlbumInfo? = nil,
         subscription: SubscriptionEntry? = nil, audiobooks: Int = 0, podcasts: Int = 0) {
        title = page.title
        switch page {
        case .music: subtitle = songCount(library.allRows.count)
        case .artists: subtitle = "\(library.artists.count) artists"
        case .favorites: subtitle = songCount(library.favoriteRows.count)
        case .recentMusic: subtitle = songCount(library.recentRows.count)
        case .albums, .soundtracks, .classical:
            if let openAlbum {
                title = openAlbum.title
                subtitle = "\(openAlbum.artist) · \(songCount(openAlbum.rows.count))"
            } else {
                subtitle = "\(albums.count) albums"
            }
        case .playlist(let id):
            title = library.playlists.first { $0.id == id }?.name ?? title
            if let subscription {
                let owner = subscription.owner?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                subtitle = (owner.isEmpty ? "" : "by \(owner) · ") + songCount(subscription.tracks.count)
            } else {
                subtitle = songCount(library.rowsByPlaylist[id]?.count ?? 0)
            }
        case .videos: subtitle = videoCount(library.videoRows.count)
        case .movies: subtitle = videoCount(library.videoRowsByCategory[.movie]?.count ?? 0)
        case .tvShows: subtitle = videoCount(library.videoRowsByCategory[.tvShow]?.count ?? 0)
        case .webVideos: subtitle = videoCount(library.videoRowsByCategory[.webVideo]?.count ?? 0)
        case .musicVideos: subtitle = videoCount(library.videoRowsByCategory[.musicVideo]?.count ?? 0)
        case .videoPlaylist(let id):
            title = library.videoPlaylists.first { $0.id == id }?.name ?? title
            subtitle = videoCount(library.rowsByVideoPlaylist[id]?.count ?? 0)
        case .audiobooks: if audiobooks > 0 { subtitle = counted(audiobooks, "book") }
        case .podcasts: if podcasts > 0 { subtitle = counted(podcasts, "podcast") }
        default: break
        }
    }
}

public func songCount(_ count: Int) -> String { counted(count, "song") }
func videoCount(_ count: Int) -> String { counted(count, "video") }
private func counted(_ count: Int, _ thing: String) -> String { "\(count) \(thing)\(count == 1 ? "" : "s")" }
