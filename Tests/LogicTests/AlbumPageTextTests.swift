import Foundation
import Testing
@testable import AppLogic

@Suite struct AlbumPageTextTests {
    @Test func missingMetadataLeavesNoSeparatorsOrDuration() {
        let album = AlbumInfo(id: "a", title: "Album", year: "", rows: [], durationMs: 30_000)
        let text = AlbumPageText(album)
        #expect(text.details.isEmpty && text.notes.isEmpty)
        #expect(text.footer == "0 SONGS")
        #expect(text.ownerRange == nil)
    }

    @Test func metadataAndLongDurationKeepTheirWording() {
        let album = AlbumInfo(id: "a", title: "Album", year: "2026", genre: "Rock", rows: [],
                              durationMs: 61 * 60_000, notes: "Some notes")
        let text = AlbumPageText(album)
        #expect(text.details == "Rock · 2026")
        #expect(text.notes == "Some notes")
        #expect(text.footer == "0 SONGS, 1 HOUR, 1 MINUTE")
    }

    @Test func ownerLinkUsesUTF16AndOnlyAppearsForServiceCredits() {
        var album = AlbumInfo(id: "p", title: "Playlist", year: "", rows: [], durationMs: 0,
                              artist: "Playlist 🎶", sourcePluginID: "service", ownerName: "Zoë 🐈")
        let text = AlbumPageText(album)
        #expect(text.artist == "Playlist 🎶 by Zoë 🐈")
        #expect((text.artist as NSString).substring(with: text.ownerRange!) == "Zoë 🐈")
        album.sourcePluginID = nil
        #expect(AlbumPageText(album).artist == "Playlist 🎶")
        #expect(AlbumPageText(album).ownerRange == nil)
    }

    @Test func collectionButtonsKeepTheirSpecificHelp() {
        #expect(AlbumPageText.download(.offered) == "Download All")
        #expect(AlbumPageText.download(.waiting) == DownloadPhase.waiting.help)
        #expect(AlbumPageText.download(nil) == nil)
        #expect(AlbumPageText.refresh(true) == "Stop Refresh")
        #expect(AlbumPageText.refresh(false) == "Refresh Playlist")
    }
}
