#if canImport(AppKitBackend)
import AppKit
import AppLogic
import Foundation
import LibraryKit
import PluginKit

extension MetadataEditorWindowController {
    @objc func lookupClicked() {
        performLookup(extended: NSApp.currentEvent?.modifierFlags.contains(.option) == true)
    }

    @objc private func runStandardLookupMenuItem() { performLookup(extended: false) }
    @objc private func runExtendedLookupMenuItem() { performLookup(extended: true) }

    func showLookupContextMenu(with event: NSEvent) {
        if isMultiEdit {
            performLookup(extended: false)
            return
        }
        let menu = NSMenu(title: "Lookup")
        let quickItem = NSMenuItem(title: "Auto-Fill Metadata & Artwork", action: #selector(runStandardLookupMenuItem), keyEquivalent: "")
        quickItem.target = self
        menu.addItem(quickItem)
        let extItem = NSMenuItem(title: "Extended Lookup…", action: #selector(runExtendedLookupMenuItem), keyEquivalent: "")
        extItem.target = self
        menu.addItem(extItem)
        NSMenu.popUpContextMenu(menu, with: event, for: lookupButton)
    }

    private func performLookup(extended: Bool) {
        if selectedTab == .lyrics, isMultiEdit || !extended { return lookUpLyrics() }
        if isMultiEdit { return lookUpEverySong() }
        guard let song = draft.songs.first else { return }
        lookUp({ await $0.matches(for: song, everywhere: extended) }) { editor, matches in
            guard let best = matches.first else {
                editor.say("No metadata matches found.")
                AppModel.shared.activity.notice("No metadata matches found.")
                return
            }
            guard extended else { return editor.apply(best, among: matches) }
            editor.pendingLookupMatches = matches
            let menu = NSMenu(title: "Extended Metadata Lookup")
            for (index, match) in matches.prefix(14).enumerated() {
                let item = NSMenuItem(title: match.summaryLabel, action: #selector(editor.lookupMatchSelected(_:)), keyEquivalent: "")
                item.target = editor
                item.tag = index
                menu.addItem(item)
            }
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: editor.lookupButton.bounds.height + 4), in: editor.lookupButton)
        }
    }

    /// Searches, then shows the answer unless other songs were opened meanwhile.
    private func lookUp<Answer: Sendable>(_ search: @escaping @Sendable (MetadataLookup) async -> Answer,
                                          then show: @escaping @MainActor (MetadataEditorWindowController, Answer) -> Void) {
        lookupTask?.cancel()
        lookupButton.isEnabled = false
        let songs = draft.songs.map(\.id), lookup = lookup
        lookupTask = Task { @MainActor [weak self] in
            let answer = await search(lookup)
            guard !Task.isCancelled, let self, self.draft.songs.map(\.id) == songs else { return }
            self.lookupButton.isEnabled = true
            self.updateLookupOptionHint(optionPressed: NSApp.currentEvent?.modifierFlags.contains(.option) == true)
            show(self, answer)
        }
    }

    private func lookUpEverySong() {
        let songs = draft.songs
        say("Looking up \(songs.count) tracks…")
        lookUp({ await $0.find(songs) }) { editor, found in
            var message = ""
            editor.edit("Auto-Fill Metadata") { message = $0.fill(from: found, decode: { Self.decodeThumbnailImage(data: $0) }) }
            editor.populateAllFields()
            editor.say(message)
        }
    }

    private func lookUpLyrics() {
        let songs = draft.songs
        say(isMultiEdit ? "Looking up \(songs.count) tracks…" : nil)
        lookUp({ await $0.lyrics(for: songs) }) { editor, lyrics in
            var message: String?
            editor.edit("Fetch Lyrics") { message = $0.fill(from: lyrics) }
            editor.lyricsTextView.string = editor.draft.text(.lyrics) ?? ""
            editor.updateSwitches()
            editor.say(message)
            if let message, !editor.isMultiEdit { AppModel.shared.activity.notice(message) }
        }
    }

    @objc private func lookupMatchSelected(_ sender: NSMenuItem) {
        guard pendingLookupMatches.indices.contains(sender.tag) else { return }
        apply(pendingLookupMatches[sender.tag], among: pendingLookupMatches)
    }

    private func apply(_ match: MetadataMatch, among matches: [MetadataMatch]) {
        edit("Auto-Fill Metadata") { $0.fill(from: match) }
        populateAllFields()
        let song = draft.songs.first?.id, lookup = lookup
        Task { @MainActor [weak self] in
            guard let data = await lookup.cover(for: match, among: matches), let image = Self.decodeThumbnailImage(data: data),
                  let self, self.draft.songs.first?.id == song else { return }
            self.editPictures("Auto-Fill Artwork") { $0.replaceCover(.init(data: data, image: image)) }
        }
    }

    @objc func searchArtworkClicked() {
        guard !isMultiEdit, let song = draft.songs.first else { return }
        lookupTask?.cancel()
        say(nil)
        searchArtworkButton.isEnabled = false
        let lookup = lookup
        lookupTask = Task { @MainActor [weak self] in
            let data = await lookup.cover(for: song)
            guard !Task.isCancelled, let self else { return }
            self.searchArtworkButton.isEnabled = true
            guard let data, let image = NSImage(data: data) else { return self.say("No album artwork found online.") }
            self.editPictures("Set Artwork") { $0.replaceCover(.init(data: data, image: image)) }
        }
    }
}
#endif
