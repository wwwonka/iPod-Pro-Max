import AppLogic
import Foundation
import SwiftCrossUI
#if canImport(AppKitBackend)
    import AppKit
    import UniformTypeIdentifiers
#endif

extension ContentView {
    /// Asks what to do with a subscribed playlist's music.
    func choose(_ question: Question) async -> Question.Answer? {
        var answer: Question.Answer?
        await presentAlert("\(question.title)\n\n\(question.detail)") {
            Button(question.action) { answer = .action }
            if let alternative = question.alternative { Button(alternative) { answer = .alternative } }
            Button(question.cancel) {}
        }
        return answer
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
