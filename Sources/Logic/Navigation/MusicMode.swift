/// How the Music page lists the library.
public enum MusicMode: String, CaseIterable, CustomStringConvertible {
    case byArtist = "By Artist"
    case allSongs = "All Songs"

    public var description: String { rawValue }
}
