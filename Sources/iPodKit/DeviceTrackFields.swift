import Foundation

/// The naming fields the sync writes on the iPod for one library track. They are always computed
/// from the library values, never from what was read back from the device, so syncing twice gives
/// the same result.
///
/// RepriseOS (the patched firmware) leaves every track whose genre is exactly "Classical" out of
/// Artists, browses its Classical menu by Composer, and shows the track's Artist (not the Album
/// Artist) under each album in Cover Flow. So for a classical track the composer becomes the
/// artist, and the performer moves into the album title.
public struct DeviceTrackFields: Equatable, Sendable {
    public static let classicalGenre = "Classical"

    public var artist: String?
    public var album: String?
    public var albumArtist: String?
    public var genre: String?
    public var composer: String?
    /// Classical tracks are never compilations: RepriseOS would file them under Soundtracks.
    public var compilation = false

    /// Key that groups tracks into one album the way the device does: (Album, Artist).
    public var albumKey: String { "\(album ?? "")\u{1}\(artist ?? "")" }

    public var sortArtist: String? { SortKey.articleAware(artist).flatMap { $0 == artist ? nil : $0 } }
    public var sortAlbumArtist: String? { SortKey.articleAware(albumArtist).flatMap { $0 == albumArtist ? nil : $0 } }

    /// True when the track is tagged Classical (any case, surrounding spaces ignored) and has a composer.
    public static func isClassical(_ t: LibraryTrack) -> Bool {
        guard let genre = t.genre?.trimmingCharacters(in: .whitespacesAndNewlines),
              genre.caseInsensitiveCompare(classicalGenre) == .orderedSame else { return false }
        return !(trimmed(t.composer) ?? "").isEmpty
    }

    public static func make(for t: LibraryTrack, groupByAlbumArtist: Bool, rules: DeviceTagRules = .repriseOS) -> DeviceTrackFields {
        if rules.classicalComposerAsArtist, isClassical(t), let composer = trimmed(t.composer) {
            let performer = trimmed(t.albumArtist) ?? trimmed(t.artist)
            var album = t.album
            if rules.classicalPerformerInAlbum, let performer, performer != composer {
                album = (album?.isEmpty == false) ? "\(album!) — \(performer)" : performer
            }
            return DeviceTrackFields(artist: composer, album: album, albumArtist: composer,
                                     genre: classicalGenre, composer: composer, compilation: false)
        }
        let albumArtist = resolvedAlbumArtist(for: t, groupByAlbumArtist: groupByAlbumArtist)
        return DeviceTrackFields(artist: albumArtist ?? t.artist, album: t.album, albumArtist: albumArtist,
                                 genre: t.genre, composer: t.composer, compilation: t.compilation && rules.compilationsInSoundtracks)
    }

    /// True for the "7998 Album" sort keys earlier versions wrote (9999 minus the year, a space,
    /// then the album), which must go so Albums is alphabetical again.
    public static func isLegacyChronoSortAlbum(_ sortAlbum: String?, album: String?) -> Bool {
        guard let sortAlbum, let album, sortAlbum.count == album.count + 5 else { return false }
        let prefix = sortAlbum.prefix(5)
        return prefix.prefix(4).allSatisfy(\.isASCII) && prefix.prefix(4).allSatisfy(\.isNumber)
            && prefix.last == " " && sortAlbum.hasSuffix(album)
    }

    /// Prefers the tagged album artist for grouping (when `groupByAlbumArtist` is on); falls back to
    /// "Various Artists" for a tagged compilation with no album artist, otherwise nil (per-track
    /// artist is used as-is). Off, this is a no-op so the on-device Artist always matches the file tag.
    static func resolvedAlbumArtist(for t: LibraryTrack, groupByAlbumArtist: Bool) -> String? {
        guard groupByAlbumArtist else { return nil }
        if let aa = t.albumArtist, !aa.isEmpty { return aa }
        if t.compilation, let a = t.artist, !a.isEmpty { return "Various Artists" }
        return nil
    }

    private static func trimmed(_ s: String?) -> String? {
        guard let s = s?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        return s
    }
}
