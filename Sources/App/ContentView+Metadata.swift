import AppLogic
import Foundation
import SwiftCrossUI
#if canImport(AppKitBackend)
    import AppKit
#endif

extension ContentView {
#if canImport(AppKitBackend)
    private func currentCommandRows() -> [TrackRow] {
        let active = TrackInfoCommand.currentSelection()
        if !active.isEmpty { return active }
        guard !navigation.selectedSongs.isEmpty, let rows = library?.allRows else { return [] }
        let ids = Set(navigation.selectedSongs)
        return rows.filter { ids.contains($0.id) }
    }

    /// The menu commands that act on the selected songs, and what the metadata editor edits.
    func connectSongCommands() {
        MetadataEditorController.shared.edits = model.metadata
        model.organization.prompts.confirm = { $0.ask() }
        devices.confirm = { $0.ask() }
        model.organization.prompts.review = { await OrganizePreviewController.shared.choice(for: $0) }
        BatchLookupCommand.onLookup = { [self] rows in model.metadata.fillMissing(rows) }
        AppCommands.fetchTrackMetadata = { [self] in
            let targets = currentCommandRows()
            if !targets.isEmpty { model.metadata.fillMissing(targets) }
        }
        AppCommands.isSelectionFavorited = { [self] in
            let targets = currentCommandRows()
            return !targets.isEmpty && targets.allSatisfy { ListAppearance.shared.isFavorite($0) }
        }
        AppCommands.toggleTrackFavorite = { [self] in
            let targets = currentCommandRows()
            guard !targets.isEmpty else { return }
            let nextFav = targets.contains { !ListAppearance.shared.isFavorite($0) }
            setFavorite(nextFav, ids: targets.map(\.id))
        }
        AppCommands.canEnqueueSelected = { [self] in
            currentCommandRows().contains { $0.path != nil }
        }
        AppCommands.enqueueSelectedNext = { [self] in
            let targets = currentCommandRows().filter { $0.path != nil }
            guard !targets.isEmpty else { return }
            PlaybackController.shared.artworkFolder = library?.artworkFolder
            PlaybackController.shared.enqueue(targets, next: true)
        }
        AppCommands.enqueueSelectedLast = { [self] in
            let targets = currentCommandRows().filter { $0.path != nil }
            guard !targets.isEmpty else { return }
            PlaybackController.shared.artworkFolder = library?.artworkFolder
            PlaybackController.shared.enqueue(targets, next: false)
        }
        AppCommands.canRevealSelectedTracks = { [self] in
            currentCommandRows().contains { $0.path != nil }
        }
        AppCommands.revealSelectedTracks = { [self] in
            let urls = currentCommandRows().compactMap { $0.path.map { URL(fileURLWithPath: $0) } }
            if !urls.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(urls) }
        }
    }

    /// Asks for a picture file and makes it this artist's photo.
    func chooseArtistPhoto(_ name: String) {
        Task {
            guard let file = await chooseFile(title: "Choose a Photo of \(name)", defaultButtonLabel: "Use Photo",
                allowSelectingFiles: true, allowSelectingDirectories: false) else { return }
            if !(await ArtistPhotoController.shared.setCustomPhoto(file, for: name)) {
                model.say("That picture couldn't be used.")
            }
        }
    }
#endif
}
