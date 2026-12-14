#if canImport(AppKitBackend)
import AppKit
import AppLogic
import Foundation
import LibraryKit

extension MetadataEditorWindowController {
    @objc func okClicked() {
        autocompleteController.dismiss()
        window?.makeFirstResponder(nil)
        commitTextViewsToDraft()
        timeEdited()
        guard let edits, !draft.songs.isEmpty else {
            window?.close()
            return
        }
        let songs = draft.songsToSave()
        let artwork = draft.artworkToSave(stored: storedCover)

        isSaving = true
        updateNavButtons()

        let activityID = "metadata-save-" + UUID().uuidString
        AppModel.shared.activity.begin(activityID, kind: .importing, title: "Saving song information")
        Task { [weak self] in
            var failure: Error?
            do { try await edits.save(songs, artwork: artwork) } catch { failure = error }
            AppModel.shared.activity.finish(activityID, error: failure?.localizedDescription)
            guard let self else { return }
            self.isSaving = false
            self.updateNavButtons()
            guard failure == nil else { return }
            self.fileInspectTask?.cancel()
            self.lookupTask?.cancel()
            self.lyricsTask?.cancel()
            self.window?.close()
        }
    }

    // MARK: - Text

    @objc func detailsFieldChanged(_ sender: NSTextField) {
        syncFieldToDraft(sender)
    }

    @objc func textDidChangeNotification(_ notification: Notification) {
        guard let control = notification.object as? NSControl else { return }
        syncFieldToDraft(control)
    }

    func syncFieldToDraft(_ control: NSControl) {
        guard let (field, text) = textFields.first(where: { $0.field === control }) else { return }
        draft.set(text, to: field.stringValue)
        updateTwin(of: field, text)
        if text == .genre { refreshSectionControl() }
        updateHeader()
        updateSortingPlaceholders()
    }

    func commitTextViewsToDraft() {
        draft.set(.comment, to: commentsTextView.string)
        draft.set(.lyrics, to: lyricsTextView.string)
    }

    // MARK: - Switches and choices

    @objc func switchClicked(_ sender: NSButton) {
        guard let option = switches.first(where: { $0.box === sender })?.option else { return }
        edit("Change Options") { $0.turn(option, on: sender.state != .off) }
        updateSwitches()
        refreshSectionControl()
    }

    @objc func customLyricsToggled() {
        let turnsOn = customLyricsCheckbox.state != .off
        if !turnsOn { draft.set(.lyrics, to: lyricsTextView.string) }
        guard !turnsOn, let question = draft.lyricsRemoval, let window else {
            turnCustomLyrics(on: turnsOn)
            if turnsOn { self.window?.makeFirstResponder(lyricsTextView) }
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = question.title
        alert.informativeText = question.detail
        let removeBtn = alert.addButton(withTitle: question.action)
        if #available(macOS 11, *) { removeBtn.hasDestructiveAction = true }
        alert.addButton(withTitle: question.cancel).keyEquivalent = "\u{1b}"
        alert.beginSheetModal(for: window) { [weak self] response in
            MainActor.assumeIsolated {
                if response == .alertFirstButtonReturn { self?.turnCustomLyrics(on: false) } else { self?.updateSwitches() }
            }
        }
    }

    private func turnCustomLyrics(on: Bool) {
        edit(on ? "Enable Custom Lyrics" : "Remove Custom Lyrics") { $0.turn(.customLyrics, on: on) }
        lyricsTextView.string = draft.text(.lyrics) ?? ""
        updateSwitches()
    }

    /// Stores the track's section in `IPPM_SECTION` without overwriting true genres like Baroque or Film Score.
    @objc func sectionChanged() {
        let index = sectionControl.selectedSegment
        guard MusicSection.allCases.indices.contains(index) else { return }
        edit("Change Section") { $0.section = MusicSection.allCases[index] }
    }

    @objc func mediaKindChosen() {
        let index = mediaKindPopup.indexOfSelectedItem
        guard draft.kinds.indices.contains(index) else { return }
        edit("Change Options") { $0.kind = $0.kinds[index] }
    }

    @objc func equalizerChosen() {
        edit("Change Options") { $0.equalizer = eqPopup.titleOfSelectedItem }
    }

    @objc func timeEdited() {
        edit("Change Time") { draft in
            if startTimeField.isEnabled { draft.setStart(startTimeField.stringValue) }
            if stopTimeField.isEnabled { draft.setStop(stopTimeField.stringValue) }
        }
        startTimeField.stringValue = draft.startText
        stopTimeField.stringValue = draft.stopText
    }

    /// A drag of the slider is undone at once, not step by step.
    @objc func volumeSliderChanged() {
        let before = pendingSliderUndo ?? draft
        draft.volume = volumeSlider.integerValue
        volumeValueLabel.stringValue = draft.volumeText
        if NSApp.currentEvent?.type == .leftMouseDragged {
            pendingSliderUndo = before
        } else {
            pendingSliderUndo = nil
            if draft != before { recordUndo("Change Volume", from: before) }
        }
    }

    @objc func favoriteClicked() {
        edit("Toggle Favorite") { $0.isFavorite.toggle() }
        updateRatingAndFavorite()
    }

    @objc func resetPlayCountClicked() {
        edit("Reset Play Count") { $0.resetPlays() }
        playCountLabel.stringValue = draft.playsText
    }
}
#endif
