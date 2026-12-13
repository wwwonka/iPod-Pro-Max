import DefaultBackend
import DeviceKit
import Foundation
import iPodKit
import MediaKit
import SwiftCrossUI

/// Plain substring search over title, artist and album, recomputed only when the rows or the
/// query change: the same array comes back otherwise, so the table doesn't reload on unrelated
/// redraws (sidebar slide, color scheme).
@MainActor
final class SearchCache: SwiftCrossUI.ObservableObject {
    private var source: [TrackRow] = []
    private var query = ""
    private var foldedQuery = ""
    private var result: [TrackRow] = []
    private var resultIndices: [Int] = []
    private var keysSource: [TrackRow] = []
    private var foldedKeys: [String] = []
    private var prewarmTask: Task<Void, Never>?
    private var prewarmToken = 0

    func filter(_ rows: [TrackRow], query: String) -> [TrackRow] {
        let sameRows = rows.sameStorage(as: source)
        if !sameRows {
            source = rows
            self.query = ""
            self.foldedQuery = ""
            self.result = []
            self.resultIndices = []
            if !rows.sameStorage(as: keysSource) {
                foldedKeys = []
                keysSource = []
                schedulePrewarm(for: rows)
            }
        }
        guard !query.isEmpty else {
            self.query = ""
            self.foldedQuery = ""
            self.result = []
            self.resultIndices = []
            return rows
        }
        if sameRows && query == self.query { return result }

        let needle = FastSearch.fold(query)
        if !rows.sameStorage(as: keysSource) {
            foldedKeys = rows.map(FastSearch.rowKey)
            keysSource = rows
        }

        let narrowing = sameRows && !self.foldedQuery.isEmpty && needle.hasPrefix(self.foldedQuery)
        var nextIndices: [Int] = []
        var nextRows: [TrackRow] = []
        if narrowing {
            nextIndices.reserveCapacity(resultIndices.count)
            nextRows.reserveCapacity(resultIndices.count)
            for i in resultIndices where FastSearch.containsUTF8(foldedKeys[i], needle: needle) {
                nextIndices.append(i)
                nextRows.append(rows[i])
            }
        } else {
            for i in rows.indices where FastSearch.containsUTF8(foldedKeys[i], needle: needle) {
                nextIndices.append(i)
                nextRows.append(rows[i])
            }
        }
        self.query = query
        self.foldedQuery = needle
        self.resultIndices = nextIndices
        self.result = nextRows
        return nextRows
    }

    private func schedulePrewarm(for rows: [TrackRow]) {
        guard rows.count >= 256 else { return }
        prewarmToken &+= 1
        let token = prewarmToken
        prewarmTask?.cancel()
        prewarmTask = Task.detached(priority: .utility) { [weak self] in
            let keys = rows.map(FastSearch.rowKey)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, !Task.isCancelled, self.prewarmToken == token else { return }
                if self.source.sameStorage(as: rows) && self.foldedKeys.isEmpty {
                    self.foldedKeys = keys
                    self.keysSource = rows
                }
            }
        }
    }
}
