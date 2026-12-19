import Testing
@testable import AppLogic

@Suite struct ScrollRevealSessionTests {
    private typealias Session = ScrollRevealSession<SongOccurrence>

    /// 40 pt rows in a 100 pt viewport: at rest the third one is half visible.
    private struct List {
        var keys: [SongOccurrence]
        var session = Session(threshold: 0.15)
        var top = 0.0

        init(_ ids: [String]) { keys = SongOccurrence.all(in: ids.map(row)); settle() }

        func items(height: Double) -> [Session.Item] {
            keys.enumerated().map { .init($1, top: Double($0) * 40, bottom: Double($0 + 1) * 40) }
                .filter { $0.bottom > top && $0.top < top + height }
        }
        mutating func settle() { session.settle(top: top, bottom: top + 100, items: items(height: 100)) }
        mutating func scroll(to top: Double, height: Double = 100) -> Session.Changes {
            self.top = top
            return session.scroll(top: top, bottom: top + height, items: items(height: height))
        }
        mutating func install(_ ids: [String]) { keys = SongOccurrence.all(in: ids.map(row)); settle() }
    }

    private static func row(_ id: String) -> TrackRow {
        TrackRow(id: id, title: id, artist: "", album: "", number: "", year: "", duration: "")
    }
    private let letters = "abcdefghijklmnopqrst".map(String.init)
    private func ids(_ keys: [SongOccurrence]) -> [String] { keys.map(\.id) }

    @Test func aSongTwiceInAListHasTwoIdentities() {
        var synced = Self.row("a")
        synced.subscriptionKey = "place-3"
        let keys = SongOccurrence.all(in: [Self.row("a"), Self.row("b"), Self.row("a"), synced])
        #expect(Set(keys).count == 4)
        #expect(keys.map(\.occurrence) == [0, 0, 1, 0])
        var list = List(["a", "b", "c", "a"])
        #expect(ids(list.scroll(to: 30).enter) == ["a"], "The second place still enters")
    }

    @Test func eachRowWaitsForItsOwnThreshold() {
        var list = List(letters)
        #expect(list.scroll(to: 0) == .init(), "Nothing moves on arrival")
        #expect(list.scroll(to: 20) == .init(), "c was already showing, d only touches the edge")
        #expect(ids(list.scroll(to: 25).wait) == ["d"], "5 of 40 pt")
        #expect(list.scroll(to: 25.5) == .init(), "Told once")
        #expect(list.session.isWaiting(list.keys[3]))
        let crossing = list.scroll(to: 26)
        #expect(ids(crossing.enter) == ["d"] && crossing.wait.isEmpty)
        #expect(!list.session.isWaiting(list.keys[3]))
        #expect(list.scroll(to: 40) == .init())
    }

    @Test func goingUpNeverPlaysAndComingBackDoesNotReplay() {
        var list = List(letters)
        // A jump enters what it lands on, all together; what it passed over isn't queued.
        #expect(ids(list.scroll(to: 400).enter) == ["k", "l", "m"])
        let up = list.scroll(to: 320)
        #expect(up.enter.isEmpty && ids(up.show) == ["i", "j"])
        #expect(list.scroll(to: 400) == .init())
        #expect(list.scroll(to: 0).enter.isEmpty)
        #expect(ids(list.scroll(to: 120).enter) == ["d", "e", "f"])
    }

    @Test func aWaitingRowPushedBackStillEntersLater() {
        var list = List(letters)
        _ = list.scroll(to: 25)
        #expect(list.scroll(to: 22) == .init() && list.session.isWaiting(list.keys[3]))
        _ = list.scroll(to: 0)
        #expect(ids(list.scroll(to: 30).enter) == ["d"])
    }

    @Test func sortingAndFilteringDoNotReplay() {
        var list = List(letters)
        _ = list.scroll(to: 100)
        list.install(letters.reversed())
        #expect(list.scroll(to: 100) == .init())
        list.top = 0
        list.install(["a", "c", "t", "e", "d"])
        #expect(ids(list.scroll(to: 100).enter).isEmpty, "All seen before, or there when the filter landed")
    }

    @Test func aResizeSettlesWhatItUncovers() {
        var list = List(letters)
        _ = list.scroll(to: 25)
        let grown = list.scroll(to: 25, height: 200)
        #expect(grown.enter.isEmpty && ids(grown.show).contains("d") && !list.session.isWaiting(list.keys[3]))
        #expect(list.scroll(to: 26, height: 200) == .init())
    }

    @Test func aNewVisitStartsOver() {
        var list = List(letters)
        #expect(ids(list.scroll(to: 40).enter) == ["d"])
        list.session.beginVisit()
        list.top = 0
        list.settle()
        #expect(ids(list.scroll(to: 40).enter) == ["d"])
    }

    @Test func anAdditionEntersOnDemandThenOnlyOnce() {
        var list = List(letters)
        #expect(list.session.trigger([list.keys[0], list.keys[3]]).enter == [list.keys[0], list.keys[3]])
        #expect(list.scroll(to: 30) == .init())
    }
}
