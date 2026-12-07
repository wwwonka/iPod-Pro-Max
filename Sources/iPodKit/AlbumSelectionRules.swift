import Foundation

/// File-style selection semantics, independent of the native grid implementation.
public enum AlbumSelectionRules {
    public static func range(in ordered: [String], from anchor: String?, to clicked: String, addingTo selected: Set<String>) -> Set<String> {
        guard let end = ordered.firstIndex(of: clicked) else { return selected }
        let start = anchor.flatMap { ordered.firstIndex(of: $0) } ?? end
        return selected.union(ordered[min(start, end)...max(start, end)])
    }
    public static func marquee(initial: Set<String>, hits: Set<String>, adding: Bool, toggling: Bool) -> Set<String> {
        if toggling { return initial.symmetricDifference(hits) }
        return adding ? initial.union(hits) : hits
    }
}
