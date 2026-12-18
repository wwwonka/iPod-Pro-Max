import Foundation
import LibraryKit
import Testing
@testable import AppLogic

@Suite @MainActor struct GameBrowserTests {
    @Test func loadingAndCancelledRefreshKeepTheirState() async throws {
        let library = try TestLibrary()
        defer { library.remove() }
        var loads: [Bool] = []
        let browser = GameBrowser(load: { _, force in loads.append(force); return .init() }, instructions: { _ in nil })
        #expect(browser.emptyTitle == "Loading…")
        #expect(browser.summary == "No games")
        await browser.refresh(nil)
        #expect(!browser.loaded)
        let cancelled = Task { await browser.refresh(library.store) }
        cancelled.cancel()
        await cancelled.value
        #expect(!browser.loaded)
        await browser.refresh(library.store, force: true)
        #expect(browser.loaded && browser.emptyTitle == "No Games Yet")
        #expect(loads == [false, true])
    }

    @Test func failedActionsExplainWhatHappenedAndAnnounceChanges() async {
        let browser = GameBrowser(load: { _, _ in .init() }, instructions: { _ in nil })
        var changes = 0
        let observation = browser.didChange.observe { changes += 1 }
        await browser.add(URL(fileURLWithPath: "/games"), store: nil, using: { _ in false })
        #expect(browser.message == "Couldn't add the folder.")
        await browser.remove(UUID(), store: nil, using: { _ in false })
        #expect(browser.message == "Couldn't remove the folder.")
        #expect(await browser.open("/games/game.ipg") == nil)
        #expect(browser.message == "This game has no instructions.")
        #expect(!browser.refuseDrop(count: 2, device: "iPod"))
        #expect(browser.message == "2 games for iPod: installing games on an iPod isn't possible yet.")
        #expect(changes == 5)
        withExtendedLifetime(observation) {}
    }

    @Test func theSectionFilterFindsGamesByTitleAndCountsThem() async throws {
        let library = try TestLibrary()
        defer { library.remove() }
        let games = ["Vortex", "Klondike", "iQuiz"].map { AlbumInfo(id: $0, title: $0, year: "", rows: [], durationMs: 0, artist: "Apple") }
        let browser = GameBrowser(load: { _, _ in .init(games: games) }, instructions: { _ in nil })
        await browser.refresh(library.store)
        let options = AlbumBrowserOptions.standard(for: .games)
        let all = browser.grid(arranged: options, filter: "", search: "")
        #expect(all.items.count == 3 && all.counter == nil && all.cover == nil)
        let one = browser.grid(arranged: options, filter: "VOR", search: "")
        #expect(one.items.map(\.title) == ["Vortex"] && one.counter == "1 game")
        #expect(browser.grid(arranged: options, filter: "VOR", search: "").items.sameStorage(as: one.items))
        let publisher = browser.grid(arranged: options, filter: "apple", search: "")
        #expect(publisher.items.isEmpty && publisher.counter == "No items", "titles only")
        #expect(publisher.cover?.message == "No games match “apple”.")
        let searched = browser.grid(arranged: options, filter: "", search: "klon")
        #expect(searched.items.map(\.title) == ["Klondike"] && searched.counter == nil, "the window's search has no counter")
        let both = browser.grid(arranged: options, filter: "o", search: "klon")
        #expect(both.counter == "1 game")
    }

    @Test func openingInstructionsClearsThePreviousMessage() async {
        let page = URL(fileURLWithPath: "/preview/index.html")
        let browser = GameBrowser(load: { _, _ in .init() }, instructions: { _ in page })
        _ = browser.refuseDrop(count: 1, device: "iPod")
        #expect(await browser.open("/game.ipg") == page)
        #expect(browser.message.isEmpty)
        #expect(GameBrowser.removeFolder("/Music/Games") == "Remove Games")
    }
}
