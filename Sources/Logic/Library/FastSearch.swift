import Foundation

/// Fast UTF-8 folded substring matching shared by track, album, and artist search caches.
public enum FastSearch {
    public static func fold(_ text: String) -> String {
        if text.utf8.allSatisfy({ $0 < 0x80 }) {
            var bytes = ContiguousArray(text.utf8)
            var changed = false
            for i in bytes.indices where bytes[i] >= 65 && bytes[i] <= 90 {
                bytes[i] &+= 32
                changed = true
            }
            return changed ? String(decoding: bytes, as: UTF8.self) : text
        }
        return text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    public static func rowKey(_ row: TrackRow) -> String {
        fold(row.title) + "\0" + fold(row.artist) + "\0" + fold(row.album)
    }

    /// `rowKey` with what only a section's filter also looks through.
    public static func filterKey(_ row: TrackRow, albumArtist: String?, genre: String?, composer: String?) -> String {
        rowKey(row) + "\0" + fold(albumArtist ?? "") + "\0" + fold(genre ?? "") + "\0" + fold(composer ?? "")
    }

    /// A playlist's name and description, for the All Playlists grid's filter.
    public static func playlistKey(_ playlist: AlbumInfo) -> String {
        fold(playlist.title) + "\0" + fold(playlist.notes ?? "")
    }

    public static func albumKey(_ album: AlbumInfo) -> String {
        fold(album.title) + "\0" + fold(album.artist)
    }

    public static func containsUTF8(_ haystack: String, needle: String) -> Bool {
        guard !needle.isEmpty else { return true }
        var result: Bool?
        haystack.utf8.withContiguousStorageIfAvailable { h in
            needle.utf8.withContiguousStorageIfAvailable { n in
                result = containsBytes(h, needle: n)
            }
        }
        return result ?? haystack.contains(needle)
    }

    private static func containsBytes(_ h: UnsafeBufferPointer<UInt8>, needle n: UnsafeBufferPointer<UInt8>) -> Bool {
        let nCount = n.count
        let hCount = h.count
        guard nCount > 0 else { return true }
        guard hCount >= nCount else { return false }
        let first = n[0]
        let limit = hCount - nCount
        var i = 0
        while i <= limit {
            if h[i] == first {
                var j = 1
                while j < nCount && h[i + j] == n[j] {
                    j += 1
                }
                if j == nCount { return true }
            }
            i += 1
        }
        return false
    }
}
