import AppLogic
import Foundation
import SwiftCrossUI
#if canImport(AppKitBackend)
    import AppKit
#endif

extension ContentView {
#if canImport(AppKitBackend)
    /// What only the Mac can show: its dialogs, the metadata editor, and the songs its lists have picked.
    func connectDialogs() {
        MetadataEditorController.shared.edits = model.metadata
        model.organization.prompts.confirm = { $0.ask() }
        model.organization.prompts.review = { await OrganizePreviewController.shared.choice(for: $0) }
        devices.confirm = { $0.ask() }
        model.playlists.confirm = { $0.ask() }
        model.playlists.askName = { $0.ask() }
        model.selected.focused = TrackInfoCommand.currentSelection
    }

    /// Asks for a picture file and makes it this artist's photo.
    func chooseArtistPhoto(_ name: String) {
        Task {
            guard let file = await chooseFile(title: "Choose a Photo of \(name)", defaultButtonLabel: "Use Photo",
                allowSelectingFiles: true, allowSelectingDirectories: false) else { return }
            if !(await model.artistPhotos.setCustomPhoto(file, for: name)) {
                model.say("That picture couldn't be used.")
            }
        }
    }
#endif
}
