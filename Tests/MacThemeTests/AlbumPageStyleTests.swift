import CoreGraphics
import Foundation
import Testing
@testable import MacTheme

@Suite struct AlbumPageStyleTests {
    @Test func coverKeepsReferenceProportionsAndBounds() {
        #expect(abs(AlbumPageStyle.coverFrame(width: 800).width - 259.2) < 0.001)
        #expect(AlbumPageStyle.coverFrame(width: 200).width == 160)
        #expect(AlbumPageStyle.coverFrame(width: 2000).width == 270)
    }

    @Test func tintCalmsVividCoversAndBlueTintsGreyCovers() {
        let grey = AlbumPageStyle.tint(hue: 0.1, saturation: 0.02)
        #expect(grey.hue == 0.58 && grey.saturation == 0.28 && grey.brightness == 0.62)
        let vivid = AlbumPageStyle.tint(hue: 0.9, saturation: 0.95)
        #expect(vivid.hue == 0.9 && vivid.saturation == 0.55 && vivid.brightness == 0.62)
        let muted = AlbumPageStyle.tint(hue: 0.4, saturation: 0.12)
        #expect(muted.hue == 0.4 && muted.saturation == 0.3)
    }

    @Test func tileDrawingAndHitRegionsShareFrames() {
        let album = AlbumTileLayout(size: CGSize(width: 160, height: 202), compact: true)
        #expect(album.shadow == CGRect(x: 0, y: 42, width: 160, height: 160))
        #expect(album.selection == album.shadow.insetBy(dx: -3, dy: -3))
        #expect(album.shadow.contains(album.play))
        let game = AlbumTileLayout(size: CGSize(width: 200, height: 200), compact: false)
        #expect(game.selection == CGRect(x: 0, y: 50, width: 200, height: 150))
        #expect(game.shadow == game.selection.insetBy(dx: 3, dy: 3))
    }

    @Test func sectionsClampZoomAndKeepTheirCoverShapes() {
        #expect(GridSection.albums.artworkSize(in: [:]) == AlbumArtworkStyle.defaultGridSize)
        #expect(GridSection.games.artworkSize(in: [:]) == 200)
        #expect(GridSection.games.artworkAspect == 0.75)
        #expect(GridSection.albums.artworkSize(in: ["albums": 2]) == 96)
        #expect(GridSection.playlists.artworkSize(in: ["playlists": 999]) == 280)
    }
}
