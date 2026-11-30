import Foundation

/// The section a song is filed in, chosen in the editor. It is stored only through tags the iPod
/// firmware understands: RepriseOS shows compilations in Soundtrack and keeps genre "Classical"
/// out of Artists, while the app's own Soundtracks and Classical shelves follow the genre.
public enum MusicSection: String, CaseIterable, Sendable {
    case none, soundtrack, classical

    public static let soundtrackGenre = "Soundtrack"

    public var title: String {
        switch self {
        case .none: "None"
        case .soundtrack: "Soundtrack"
        case .classical: "Classical"
        }
    }

    /// The section a song's tags put it in. Matches the exact genres this enum writes (any case).
    public static func of(genre: String?, compilation: Bool) -> MusicSection {
        let g = genre?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if g.caseInsensitiveCompare(DeviceTrackFields.classicalGenre) == .orderedSame { return .classical }
        if g.caseInsensitiveCompare(soundtrackGenre) == .orderedSame && compilation { return .soundtrack }
        return .none
    }

    /// The tags to write to file the song in this section. Leaving a section clears its genre and,
    /// for Soundtrack, the compilation flag; any other genre is kept.
    public func apply(genre: String?, compilation: Bool) -> (genre: String?, compilation: Bool) {
        switch self {
        case .soundtrack: return (Self.soundtrackGenre, true)
        case .classical: return (DeviceTrackFields.classicalGenre, false)
        case .none:
            let previous = Self.of(genre: genre, compilation: compilation)
            switch previous {
            case .none: return (genre, compilation)
            case .soundtrack: return (nil, false)
            case .classical: return (nil, compilation)
            }
        }
    }
}
