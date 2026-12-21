/// How the sidebar's section title changes. A click on the rail rolls it vertically (the old title
/// leaves upward and the new one rises from below when moving down the rail, and the other way when
/// moving up); a page swipe already moves the whole sidebar, so its title doesn't roll.
public enum SectionTitleTransition: Equatable, Sendable {
    case none
    case fade
    /// `upward`: the old title leaves upward, the new one enters from below.
    case roll(upward: Bool)

    public static func choose(byRailClick: Bool, from: Int?, to: Int?, reduceMotion: Bool) -> SectionTitleTransition {
        guard byRailClick, let from, let to, from != to else { return .none }
        return reduceMotion ? .fade : .roll(upward: to > from)
    }
}
