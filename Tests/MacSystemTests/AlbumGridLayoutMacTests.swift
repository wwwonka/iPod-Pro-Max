#if os(macOS)
import AppKit
import AppLogic
import MacTheme
import Testing
@testable import AppUI

@MainActor
@Suite struct AlbumGridLayoutMacTests {
    private func makeAlbums(count: Int) -> [AlbumInfo] {
        (0..<count).map { index in
            AlbumInfo(
                id: "album-\(index)",
                title: "Album \(index)",
                year: "2024",
                artworkKey: nil,
                rows: [],
                durationMs: 0,
                artist: "Artist \(index)"
            )
        }
    }

    private func makeGrid(width: CGFloat, albumCount: Int, artworkSize: Double = 160) throws -> (NSScrollView, AlbumCollectionView, AlbumBrowser.Coordinator) {
        let coordinator = AlbumBrowser.Coordinator()
        coordinator.albums = makeAlbums(count: albumCount)
        coordinator.artworkSize = artworkSize
        let scroll = AlbumBrowser.makeScroll(coordinator: coordinator)
        scroll.scrollerStyle = .overlay
        scroll.frame = NSRect(x: 0, y: 0, width: width, height: 800)
        let collection = try #require(scroll.documentView as? AlbumCollectionView)
        collection.frame = NSRect(x: 0, y: 0, width: width, height: 800)
        scroll.layoutSubtreeIfNeeded()
        coordinator.reflow(collection, reload: true, animated: false)
        collection.layoutSubtreeIfNeeded()
        return (scroll, collection, coordinator)
    }

    @Test func offscreenCollectionPlacesExactColumnsAndSymmetricDynamicMargins() throws {
        for width in [800.0, 1000.0, 1400.0] {
            let expected = AlbumGridLayout(width: width, artworkSize: 160, isAlbums: true)
            let (_, collection, coordinator) = try makeGrid(width: width, albumCount: expected.columns * 2 + 2)
            #expect(coordinator.columns == expected.columns)

            let layout = try #require(collection.collectionViewLayout as? AlbumGridFlowLayout)
            #expect(abs(Double(layout.sectionInset.left) - expected.margin) < 1e-3)
            #expect(abs(Double(layout.sectionInset.right) - expected.margin) < 1e-3)
            #expect(abs(Double(layout.sectionInset.top) - AlbumArtworkStyle.gridMargin) < 1e-6)
            #expect(abs(Double(layout.sectionInset.bottom) - AlbumArtworkStyle.gridMargin) < 1e-6)

            var firstRowY: CGFloat?
            for col in 0..<expected.columns {
                let attrs = try #require(collection.layoutAttributesForItem(at: IndexPath(item: col, section: 0)))
                if let y = firstRowY {
                    #expect(abs(attrs.frame.minY - y) < 1e-3)
                } else {
                    firstRowY = attrs.frame.minY
                }
                let expectedX = expected.margin + Double(col) * (expected.tileWidth + expected.columnGap)
                #expect(abs(Double(attrs.frame.minX) - expectedX) < 1e-3)
                #expect(abs(Double(attrs.frame.width) - expected.tileWidth) < 1e-3)
            }

            let lastInFirstRow = try #require(collection.layoutAttributesForItem(at: IndexPath(item: expected.columns - 1, section: 0)))
            #expect(abs(Double(lastInFirstRow.frame.maxX) - (width - expected.margin)) < 1e-3)

            // Incomplete last row keeps the exact left-aligned column positions of full rows.
            for col in 0..<2 {
                let fullRowAttrs = try #require(collection.layoutAttributesForItem(at: IndexPath(item: col, section: 0)))
                let lastRowAttrs = try #require(collection.layoutAttributesForItem(at: IndexPath(item: expected.columns * 2 + col, section: 0)))
                #expect(abs(lastRowAttrs.frame.minX - fullRowAttrs.frame.minX) < 1e-3)
                #expect(lastRowAttrs.frame.minY > fullRowAttrs.frame.minY)
            }

            let elementAttrs = layout.layoutAttributesForElements(in: collection.bounds).filter { $0.representedElementCategory == .item }
            #expect(elementAttrs.count == expected.columns * 2 + 2)
        }
    }

    @Test func fewerAlbumsThanColumnsStayLeftAlignedAtDynamicMargin() throws {
        let width = 1000.0
        let expected = AlbumGridLayout(width: width, artworkSize: 160, isAlbums: true)
        #expect(expected.columns > 2)

        let (_, collection, _) = try makeGrid(width: width, albumCount: 2)
        let first = try #require(collection.layoutAttributesForItem(at: IndexPath(item: 0, section: 0)))
        let second = try #require(collection.layoutAttributesForItem(at: IndexPath(item: 1, section: 0)))

        #expect(abs(first.frame.minY - second.frame.minY) < 1e-3)
        #expect(abs(Double(first.frame.minX) - expected.margin) < 1e-3)
        #expect(abs(Double(second.frame.minX) - (expected.margin + expected.tileWidth + expected.columnGap)) < 1e-3)
        #expect(abs(Double(first.frame.width) - expected.tileWidth) < 1e-3)
        #expect(abs(Double(second.frame.width) - expected.tileWidth) < 1e-3)
    }
}
#endif
