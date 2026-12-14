import Foundation

/// The library section a song belongs to (`IPPM_SECTION` tag).
/// Legacy `"none"` values decode and normalize to `.pop`.
public enum MusicSection: String, CaseIterable, Codable, Sendable {
    case pop
    case soundtrack
    case classical

    public static let soundtrackGenre = "Soundtrack"
    public static let classicalGenre = "Classical"
    public static let tagKey = "IPPM_SECTION"

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        self = Self(tagValue: raw) ?? .pop
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public init?(tagValue: String?) {
        guard let trimmed = tagValue?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        switch trimmed.lowercased() {
        case "pop", "none": self = .pop
        case "soundtrack", "soundtracks": self = .soundtrack
        case "classical": self = .classical
        default: return nil
        }
    }

    public var tagValue: String { rawValue }

    public var title: String {
        switch self {
        case .pop: "Pop"
        case .soundtrack: "Soundtrack"
        case .classical: "Classical"
        }
    }

    /// Fallback inference from legacy genre/compilation tags when `IPPM_SECTION` is absent.
    public static func of(genre: String?, compilation: Bool) -> MusicSection {
        let g = genre?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if g.caseInsensitiveCompare(classicalGenre) == .orderedSame { return .classical }
        if g.caseInsensitiveCompare(soundtrackGenre) == .orderedSame && compilation { return .soundtrack }
        return .pop
    }

    public static func resolve(explicit: MusicSection?, genre: String?, compilation: Bool) -> MusicSection {
        explicit ?? of(genre: genre, compilation: compilation)
    }

    /// Legacy genre/compilation helper kept for fallback compatibility; explicit `IPPM_SECTION` is
    /// authoritative when written directly on the track.
    public func apply(genre: String?, compilation: Bool) -> (genre: String?, compilation: Bool) {
        switch self {
        case .soundtrack: return (Self.soundtrackGenre, true)
        case .classical: return (Self.classicalGenre, false)
        case .pop:
            let previous = Self.of(genre: genre, compilation: compilation)
            switch previous {
            case .pop: return (genre, compilation)
            case .soundtrack: return (nil, false)
            case .classical: return (nil, compilation)
            }
        }
    }
}
