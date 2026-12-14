/// Which speaker parts change, in their drawing order. The renderer supplies timing and motion.
public struct SpeakerTransition: Equatable, Sendable {
    public enum Part: Equatable, Sendable {
        case wave(index: Int, visible: Bool)
        case slash(appearing: Bool)
    }

    public let parts: [Part]
    public let symbol: String

    public init(from oldLevel: Int, to newLevel: Int) {
        symbol = newLevel == 0 ? "speaker.slash.fill" : "speaker.wave.\(newLevel).fill"
        if oldLevel < 0 {
            parts = []
        } else if newLevel == 0 {
            parts = (0..<max(0, oldLevel)).reversed().map { .wave(index: $0, visible: false) } + [.slash(appearing: true)]
        } else if oldLevel == 0 {
            parts = [.slash(appearing: false)] + (0..<newLevel).map { .wave(index: $0, visible: true) }
        } else if newLevel > oldLevel {
            parts = (oldLevel..<newLevel).map { .wave(index: $0, visible: true) }
        } else {
            parts = (newLevel..<oldLevel).reversed().map { .wave(index: $0, visible: false) }
        }
    }

    public static func level(of symbol: String) -> Int {
        symbol == "speaker.slash.fill" ? 0 : symbol.contains("1") ? 1 : symbol.contains("2") ? 2 : symbol.contains("3") ? 3 : 0
    }
}
