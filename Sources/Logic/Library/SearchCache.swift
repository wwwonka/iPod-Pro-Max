import Foundation

/// Plain substring search over title, artist and album, for the long lists of songs: their words are
/// folded in the background as soon as the list is shown, so that the first letter typed finds at once.
@MainActor
public final class SearchCache {
    private var search = IncrementalSearch(words: FastSearch.rowKey)
    private var preparation: Task<Void, Never>?

    public init() {}

    public func filter(_ rows: [TrackRow], query: String) -> [TrackRow] {
        if !rows.sameStorage(as: search.items) { prepare(rows) }
        return search.filter(rows, query: query)
    }

    private func prepare(_ rows: [TrackRow]) {
        preparation?.cancel()
        guard rows.count >= 256 else { return }
        preparation = Task.detached(priority: .utility) { [weak self] in
            let keys = rows.map(FastSearch.rowKey)
            guard !Task.isCancelled else { return }
            await self?.keep(keys, for: rows)
        }
    }

    private func keep(_ keys: [String], for rows: [TrackRow]) { search.prepare(keys, for: rows) }
}
