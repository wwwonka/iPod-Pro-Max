#if os(macOS)
import AppKit
import AppLogic
import Testing
@testable import AppUI

/// The All Playlists tile menu, with the unofficial songs option of a subscription.
@MainActor
@Suite struct CollectionMenuTests {
    private let title = SubscriptionController.keepUnofficialOutTitle

    private func choose(_ item: NSMenuItem) {
        _ = NSApplication.shared.sendAction(item.action!, to: item.target, from: item)
    }

    @Test func anEmptyPlaylistHasAMenuOnlyForTheOption() throws {
        #expect(CollectionContextMenu.menu(title: "Empty", tracks: [], onPlay: { _, _ in }) == nil)
        for on in [true, false] {
            var chosen: [Bool] = []
            let menu = try #require(CollectionContextMenu.menu(title: "Empty", tracks: [], onPlay: { _, _ in },
                                                               unofficial: .init(on: on, set: { chosen.append($0) })))
            #expect(menu.items.map(\.title) == [title])
            #expect(menu.items[0].state == (on ? .on : .off))
            choose(menu.items[0])
            #expect(chosen == [!on])
        }
    }

    @Test func rightClickingAPlaylistTileAsksForThatTile() throws {
        for kind in [PageLayout.GridKind.playlists, .albums] {
            let coordinator = AlbumBrowser.Coordinator()
            coordinator.kind = kind
            coordinator.albums = [AlbumInfo(id: "playlist:empty", title: "Empty", year: "", rows: [], durationMs: 0)]
            var asked: [String] = []
            coordinator.unofficialOption = { tile in
                asked.append(tile)
                return .init(on: true, set: { _ in })
            }
            let scroll = AlbumBrowser.makeScroll(coordinator: coordinator)
            scroll.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
            let window = NSWindow(contentRect: scroll.frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.contentView = scroll
            let collection = try #require(scroll.documentView as? AlbumCollectionView)
            collection.reloadData()
            window.layoutIfNeeded()
            collection.layoutSubtreeIfNeeded()
            let tile = try #require(collection.layoutAttributesForItem(at: IndexPath(item: 0, section: 0))).frame
            let click = try #require(NSEvent.mouseEvent(
                with: .rightMouseDown, location: collection.convert(NSPoint(x: tile.midX, y: tile.midY), to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1))
            let menu = collection.menu(for: click)
            if kind == .playlists {
                #expect(menu?.items.map(\.title) == [title])
                #expect(asked == ["playlist:empty"])
                if let menu { collection.menuDidClose(menu) }
            } else {
                #expect(menu == nil)
                #expect(asked.isEmpty)
            }
        }
    }
}
#endif
