/// Whether an artist's page keeps its scroll position when its rows are rebuilt: yes for the same
/// artist and the same albums (a favourite, a tag or a play count changed), no for another artist
/// or other albums, which start from the top.
public enum ArtistScrollPolicy {
    public static func keepsPlace(sameArtist: Bool, oldAlbums: [String], newAlbums: [String]) -> Bool {
        sameArtist && oldAlbums == newAlbums
    }
}
