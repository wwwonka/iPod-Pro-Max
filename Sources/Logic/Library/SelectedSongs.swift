import Foundation

/// The songs picked, whichever list they are in, and what the menu bar does with them.
@MainActor
public final class SelectedSongs {
    /// What is picked in the list that has the keyboard. Empty when it doesn't say.
    public var focused: () -> [TrackRow] = { [] }

    private let session: LibrarySession, navigation: AppNavigation, appearance: ListAppearance
    private let playback: PlaybackController, metadata: MetadataEdits

    init(session: LibrarySession, navigation: AppNavigation, appearance: ListAppearance, playback: PlaybackController, metadata: MetadataEdits) {
        self.session = session
        self.navigation = navigation
        self.appearance = appearance
        self.playback = playback
        self.metadata = metadata
    }

    public var rows: [TrackRow] {
        let active = focused()
        if !active.isEmpty { return active }
        guard !navigation.selectedSongs.isEmpty, let rows = session.library?.songRows else { return [] }
        let ids = Set(navigation.selectedSongs)
        return rows.filter { ids.contains($0.id) }
    }

    /// Those whose file is here; a subscribed song may not be yet.
    private var playable: [TrackRow] { rows.filter { $0.path != nil } }
    public var canPlay: Bool { rows.contains { $0.path != nil } }
    public var files: [URL] { playable.map { URL(fileURLWithPath: $0.path!) } }

    public func enqueue(next: Bool) {
        let songs = playable
        if !songs.isEmpty { playback.enqueue(songs, covers: session.library?.artworkFolder, next: next) }
    }

    public var areFavorites: Bool {
        let songs = rows
        return !songs.isEmpty && songs.allSatisfy(appearance.isFavorite)
    }

    /// All become favorites, unless they all are.
    public func toggleFavorite() {
        let songs = rows
        if !songs.isEmpty { session.setFavorite(!songs.allSatisfy(appearance.isFavorite), ids: songs.map(\.id)) }
    }

    public func fillMissingMetadata() {
        let songs = rows
        if !songs.isEmpty { metadata.fillMissing(songs) }
    }
}
