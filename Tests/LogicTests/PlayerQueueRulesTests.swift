import Foundation
import Testing
@testable import AppLogic

@Suite struct PlayerQueueRulesTests {
    @Test func queueDragOutHonorsCancellationAndEmptySelection() {
        #expect(!PlayerQueueRules.removesAfterDrag(cancelled: true, hasTracks: true, deleting: false, droppedOutside: true))
        #expect(!PlayerQueueRules.removesAfterDrag(cancelled: true, hasTracks: true, deleting: true, droppedOutside: false))
        #expect(!PlayerQueueRules.removesAfterDrag(cancelled: false, hasTracks: false, deleting: true, droppedOutside: true))
        #expect(PlayerQueueRules.removesAfterDrag(cancelled: false, hasTracks: true, deleting: false, droppedOutside: true))
        #expect(PlayerQueueRules.removesAfterDrag(cancelled: false, hasTracks: true, deleting: true, droppedOutside: false))
        #expect(!PlayerQueueRules.removesAfterDrag(cancelled: false, hasTracks: true, deleting: false, droppedOutside: false))

        let track = TrackRow(id: "queue", title: "Song", artist: "Artist", album: "Album", number: "", year: "", duration: "1:00", playbackTitle: "Episode")
        #expect(PlayerQueueRules.title(track, current: true) == "▶  Episode")
        #expect(PlayerQueueRules.title(track, current: false) == "Episode")

        let rows = ["current", "a", "b"].map { id in var row = track; row.id = id; return row }
        #expect(PlayerQueueRules.movableIDs(IndexSet([0, 1, 2, 99]), in: rows) == ["a", "b"])
        #expect(PlayerQueueRules.movableIDs(IndexSet([0]), in: rows).isEmpty)

        #expect(PlayerQueueRules.repeatSymbol(for: .off) == "repeat")
        #expect(PlayerQueueRules.repeatSymbol(for: .all) == "repeat")
        #expect(PlayerQueueRules.repeatSymbol(for: .one) == "repeat.1")
    }
}
