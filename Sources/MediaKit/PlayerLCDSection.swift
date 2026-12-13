/// One navigation ring for playback displays and temporary player activities.
public enum PlayerLCDSection: Equatable, Sendable {
    case playback(PlayerLCDMode)
    case activity(String)

    public static func next(from current: Self, direction: Int, hasLyrics: Bool, activityIDs: [String]) -> Self {
        let sections = PlayerLCDMode.allCases.filter { $0 != .lyrics || hasLyrics }.map(Self.playback)
            + activityIDs.map(Self.activity)
        let index = sections.firstIndex(of: current) ?? 0
        let count = sections.count
        return sections[((index + direction) % count + count) % count]
    }
}
