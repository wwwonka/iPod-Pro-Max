import AppLogic
import Foundation
import SwiftCrossUI
#if canImport(AppKitBackend)
    import AppKit
    import UniformTypeIdentifiers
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

    /// Asks what to do with a subscribed playlist's music.
    func choose(_ question: Question) async -> Question.Answer? {
        await presentAlert(question)
    }

    func pickCoverImage(forPlaylistID id: String) {
        #if canImport(AppKitBackend)
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if #available(macOS 11.0, *) {
            panel.allowedContentTypes = [.image]
        } else {
            panel.allowedFileTypes = ["jpg", "jpeg", "png", "heic", "tiff", "webp", "bmp", "gif"]
        }
        panel.prompt = "Choose Cover"
        panel.message = "Choose an image (converted to 1:1 sRGB JPEG, 300–640 px, ≤ 256 KB)."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        subscriptions.edits.setCover(url, of: id)
        #endif
    }

#if canImport(AppKitBackend)
    /// ⌘V on a playlist's link, outside a text field, offers to subscribe to it.
    func installSubscriptionPasteMonitor() {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard flags == .command,
                  event.charactersIgnoringModifiers?.lowercased() == "v" else {
                return event
            }
            let responder = NSApp.keyWindow?.firstResponder
            if responder is NSText || responder is NSTextView {
                return event
            }
            guard let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !clip.isEmpty,
                  let matched = subscriptions.source(at: clip),
                  matched.plugin != nil else {
                return event
            }
            Task { @MainActor in
                AppCommands.newSubscription?(matched.url.absoluteString)
            }
            return nil
        }
    }
#endif
}
