import Testing
@testable import AppLogic

@Suite struct ScrollRevealSessionTests {
    private typealias Session = ScrollRevealSession<SongOccurrence>

    /// 40 pt rows in a 600 pt viewport: fifteen at rest, the zone where rows may be entering being the last 200 pt.
    private struct List {
        static let full = 0.32
        var keys: [SongOccurrence]
        var session = Session(threshold: 0.15, fullDuration: full, shortestDuration: 0.06)
        var top = 0.0, time = 100.0, height = 600.0
        /// When each row still entering is done.
        var playing: [Int: Double] = [:]

        init(_ rows: [TrackRow]) { keys = SongOccurrence.all(in: rows); settle() }

        var items: [Session.Item] {
            keys.enumerated().map { .init($1, top: Double($0) * 40, bottom: Double($0 + 1) * 40) }
                .filter { $0.bottom > top && $0.top < top + height }
        }
        func row(_ key: SongOccurrence) -> Int { keys.firstIndex(of: key)! }
        mutating func settle() { session.settle(top: top, bottom: top + height, items: items); playing = [:] }
        mutating func scroll(to top: Double, after elapsed: Double = 1.0 / 60) -> Session.Changes {
            self.top = top
            time += elapsed
            let changes = session.scroll(top: top, bottom: top + height, time: time, items: items)
            for key in changes.show { playing[row(key)] = nil }
            for entrance in changes.enter { playing[row(entrance.key)] = time + entrance.duration }
            playing = playing.filter { $0.value > time }
            return changes
        }
        /// Scrolls at `speed` viewports per second; what entered on the way.
        mutating func glide(to end: Double, speed: Double, each: (List) -> Void = { _ in }) -> [Int: Double] {
            var entered: [Int: Double] = [:]
            let step = height * speed / 60 * (end < top ? -1 : 1)
            while top != end {
                let next = abs(end - top) <= abs(step) ? end : top + step
                for entrance in scroll(to: next).enter { entered[row(entrance.key)] = entrance.duration }
                each(self)
            }
            return entered
        }
        /// Rows still entering, or waiting to, above the lowest third.
        var unreadable: [Int] {
            keys.indices.filter { row in
                let y = Double(row) * 40 - top
                return y + 40 > 0 && y < height * 2 / 3 - 0.001 && (playing[row] != nil || session.isWaiting(keys[row]))
            }
        }
    }

    private static func song(_ id: String) -> TrackRow {
        TrackRow(id: id, title: id, artist: "", album: "", number: "", year: "", duration: "")
    }
    private func songs(_ range: Range<Int>) -> [TrackRow] { range.map { Self.song("\($0)") } }

    @Test func aSongTwiceInAListHasTwoIdentities() {
        var synced = Self.song("a")
        synced.subscriptionKey = "place-3"
        let keys = SongOccurrence.all(in: [Self.song("a"), Self.song("b"), Self.song("a"), synced])
        #expect(Set(keys).count == 4)
        #expect(keys.map(\.occurrence) == [0, 0, 1, 0])
        var list = List(songs(0..<15) + songs(0..<5))
        #expect(list.glide(to: 40, speed: 0.2)[15] != nil, "The second place still enters")
    }

    @Test func eachRowWaitsForItsOwnThreshold() {
        var list = List(songs(0..<100))
        #expect(list.scroll(to: 0) == .init(), "Nothing moves on arrival")
        #expect(list.scroll(to: 5).wait == [list.keys[15]], "5 of 40 pt")
        #expect(list.scroll(to: 5.5) == .init(), "Told once")
        #expect(list.session.isWaiting(list.keys[15]))
        let crossing = list.scroll(to: 6)
        #expect(crossing.enter.map(\.key) == [list.keys[15]] && crossing.wait.isEmpty)
        #expect(!list.session.isWaiting(list.keys[15]))
        #expect(list.scroll(to: 20) == .init())
    }

    @Test func slowScrollingKeepsTheFullEntrance() {
        for speed in [0.1, 0.5, 0.9] {
            var list = List(songs(0..<200))
            let entered = list.glide(to: 1200, speed: speed) { #expect($0.unreadable.isEmpty) }
            #expect(entered.count == 30 && entered.values.allSatisfy { $0 == List.full })
        }
    }

    @Test func entrancesShortenWithSpeedAndStayInTheLowestThird() {
        var previous = List.full
        for speed in [1.5, 2.5, 4.0] {
            var list = List(songs(0..<600))
            // The first event after a pause tells little of the speed: the rows it brings are cut short by the next ones.
            _ = list.glide(to: 600, speed: speed) { #expect($0.unreadable.isEmpty) }
            let entered = list.glide(to: 12_000, speed: speed) { #expect($0.unreadable.isEmpty) }
            let longest = entered.values.max() ?? 0
            #expect(entered.count > 250 && longest < previous && longest >= 0.06)
            previous = longest
        }
        var list = List(songs(0..<600))
        _ = list.glide(to: 600, speed: 12) { #expect($0.unreadable.isEmpty) }
        let tooFast = list.glide(to: 12_000, speed: 12) { #expect($0.unreadable.isEmpty) }
        #expect(tooFast.isEmpty, "Nobody would see them enter")
    }

    @Test func aFlickIsReadableFromItsFirstFrames() {
        var list = List(songs(0..<600))
        _ = list.glide(to: 60, speed: 0.4)
        #expect(!list.playing.isEmpty)
        _ = list.glide(to: 3000, speed: 5) { #expect($0.unreadable.isEmpty) }
    }

    @Test func inertiaReturnsToTheSlowEntranceAndNothingIsLeftBehind() {
        var list = List(songs(0..<900)), speed = 6.0, last = 0.0
        while speed > 0.02 {
            for entrance in list.scroll(to: list.top + speed * 10).enter { last = entrance.duration }
            #expect(list.unreadable.isEmpty)
            speed *= 0.96
        }
        #expect(last == List.full)
        _ = list.session.rest()
        #expect(list.keys.allSatisfy { !list.session.isWaiting($0) })
        #expect(list.session.speed == 0)
    }

    @Test func aRowLeftAtTheEdgeEntersWhenTheListStops() {
        var list = List(songs(0..<100))
        _ = list.scroll(to: 4)
        #expect(list.session.isWaiting(list.keys[15]))
        #expect(list.session.rest().enter == [.init(key: list.keys[15], duration: List.full)])
        #expect(list.session.rest().isEmpty)
        #expect(list.scroll(to: 10, after: 1) == .init(), "Once")
    }

    @Test func aJumpAfterAPauseIsFast() {
        var list = List(songs(0..<100))
        let jump = list.scroll(to: 1200, after: 30)
        #expect(jump.enter.isEmpty && jump.show.count == 15)
        #expect(list.session.speed == 20)
    }

    @Test func goingUpNeverPlaysAndComingBackDoesNotReplay() {
        var list = List(songs(0..<100))
        _ = list.scroll(to: 1200, after: 1)
        let up = list.scroll(to: 1120, after: 1)
        #expect(up.enter.isEmpty && up.show.map(list.row) == [28, 29])
        #expect(list.scroll(to: 1200, after: 1) == .init())
        #expect(list.glide(to: 0, speed: 1).isEmpty)
        #expect(list.glide(to: 400, speed: 0.5).isEmpty)
    }

    @Test func aWaitingRowPushedBackStillEntersLater() {
        var list = List(songs(0..<100))
        _ = list.scroll(to: 5)
        #expect(list.scroll(to: 2) == .init() && list.session.isWaiting(list.keys[15]))
        _ = list.scroll(to: 0)
        #expect(list.session.rest().isEmpty, "Gone from the viewport")
        #expect(list.glide(to: 20, speed: 0.3).keys.sorted() == [15])
    }

    @Test func sortingAndFilteringDoNotReplay() {
        var list = List(songs(0..<100))
        _ = list.glide(to: 400, speed: 0.5)
        list.keys = SongOccurrence.all(in: songs(0..<100).reversed())
        list.settle()
        #expect(list.scroll(to: 400) == .init())
        list.top = 0
        list.keys = SongOccurrence.all(in: songs(0..<25))
        list.settle()
        #expect(list.glide(to: 400, speed: 0.5).isEmpty)
    }

    @Test func aResizeSettlesWhatItUncovers() {
        var list = List(songs(0..<100))
        _ = list.scroll(to: 5)
        list.height = 800
        let grown = list.scroll(to: 5)
        #expect(grown.enter.isEmpty && grown.show.contains(list.keys[15]) && !list.session.isWaiting(list.keys[15]))
    }

    @Test func aNewVisitStartsOver() {
        var list = List(songs(0..<100))
        #expect(list.glide(to: 40, speed: 0.3).keys.contains(15))
        list.session.beginVisit()
        list.top = 0
        list.settle()
        #expect(list.glide(to: 40, speed: 0.3).keys.contains(15))
    }
}
