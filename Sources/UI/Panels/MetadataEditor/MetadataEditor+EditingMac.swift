import AppLogic
#if canImport(AppKitBackend)
import AppKit
import Foundation
import iPodKit
import LibraryKit

extension MetadataEditorWindowController {
    @objc func okClicked() {
        autocompleteController.dismiss()
        window?.makeFirstResponder(nil)
        commitTextViewsToDraft()
        guard let draft else {
            window?.close()
            return
        }
        let tracksToSave: [LibraryTrack]
        if isMultiEdit {
            let sourceDraft = draft.finalizedTrack()
            tracksToSave = multiTracks.map { applyDirtyFields(from: sourceDraft, draftModel: draft, to: $0) }
        } else {
            tracksToSave = [draft.finalizedTrack()]
        }
        let primaryArtworkData: Data?
        let extraArtworkData: [Data]?
        let perTrackArtworkData: [UUID: Data]?
        if !isMultiEdit && draft.artworksModified {
            var resolvedPrimary = draft.artworks.first?.data
            if resolvedPrimary == nil, let key = draft.track.artworkKey, !key.isEmpty, let folder = artworkFolder {
                resolvedPrimary = try? Data(contentsOf: folder.appendingPathComponent("\(key).jpg"))
            }
            primaryArtworkData = resolvedPrimary ?? Data()
            extraArtworkData = draft.artworks.dropFirst().compactMap(\.data)
            perTrackArtworkData = nil
        } else {
            primaryArtworkData = (!isMultiEdit || dirtyFields.contains(.artwork)) ? draft.customArtworkData : nil
            extraArtworkData = nil
            perTrackArtworkData = (isMultiEdit && !dirtyFields.contains(.artwork) && !multiArtworkByTrackID.isEmpty)
                ? multiArtworkByTrackID
                : nil
        }
        guard let onSaveTracks else {
            window?.close()
            return
        }

        isSaving = true
        updateNavButtons()

        let activityID = "metadata-save-" + UUID().uuidString
        PlayerActivityController.shared.begin(activityID, kind: .importing, title: "Saving song information")
        onSaveTracks(tracksToSave, primaryArtworkData, extraArtworkData, perTrackArtworkData) { [weak self] result in
            switch result {
            case .success: PlayerActivityController.shared.finish(activityID)
            case .failure(let error): PlayerActivityController.shared.finish(activityID, error: error.localizedDescription)
            }
            guard let self else { return }
            self.isSaving = false
            self.updateNavButtons()
            switch result {
            case .success:
                self.fileInspectTask?.cancel()
                self.lookupTask?.cancel()
                self.lyricsTask?.cancel()
                self.window?.close()
            case .failure: break
            }
        }
    }

    private func applyDirtyFields(from source: LibraryTrack, draftModel: MetadataDraft, to target: LibraryTrack) -> LibraryTrack {
        var t = target
        for field in dirtyFields {
            switch field {
            case .title: t.title = source.title
            case .artist: t.artist = source.artist
            case .album: t.album = source.album
            case .albumArtist: t.albumArtist = source.albumArtist
            case .composer: t.composer = source.composer
            case .showComposer: t.showComposerInAllViews = source.showComposerInAllViews
            case .grouping: t.grouping = source.grouping
            case .genre: t.genre = source.genre
            case .section: t.section = source.section
            case .year: t.year = source.year
            case .trackNumber: t.trackNumber = source.trackNumber
            case .trackCount: t.trackCount = source.trackCount
            case .discNumber: t.discNumber = source.discNumber
            case .discCount: t.discCount = source.discCount
            case .compilation: t.compilation = source.compilation
            case .rating: t.rating = source.rating
            case .favorite: t.isFavorite = source.isFavorite
            case .bpm: t.bpm = source.bpm
            case .resetPlayCount:
                t.playCount = 0
                t.lastPlayed = nil
            case .comments: t.comment = source.comment
            case .artwork: t.artworkKey = source.artworkKey
            case .lyrics: t.lyrics = source.lyrics
            case .customLyrics: t.customLyrics = source.customLyrics
            case .mediaKind: t.kind = source.kind
            case .startTime:
                t.startTimeMs = draftModel.hasStartTime ? max(0, min(draftModel.startTimeMs, max(0, t.durationMs))) : nil
            case .stopTime:
                if draftModel.hasStopTime {
                    let minStop = t.startTimeMs ?? 0
                    t.stopTimeMs = max(minStop, min(draftModel.stopTimeMs, max(minStop, t.durationMs)))
                } else {
                    t.stopTimeMs = nil
                }
            case .rememberPosition: t.rememberPlaybackPosition = source.rememberPlaybackPosition
            case .skipShuffling: t.skipWhenShuffling = source.skipWhenShuffling
            case .volumeAdjustment: t.volumeAdjustment = source.volumeAdjustment
            case .eqPreset: t.eqPreset = source.eqPreset
            case .sortTitle: t.sortTitle = source.sortTitle
            case .sortAlbum: t.sortAlbum = source.sortAlbum
            case .sortAlbumArtist: t.sortAlbumArtist = source.sortAlbumArtist
            case .sortArtist: t.sortArtist = source.sortArtist
            case .sortComposer: t.sortComposer = source.sortComposer
            }
        }
        // Typed lyrics decide; otherwise the file keeps the lyrics it has (or doesn't).
        if t.customLyrics == true { t.hasLyrics = LyricsText.isReal(t.lyrics) }
        t.dateModified = Date()
        return t
    }

    @objc func customLyricsToggled() {
        let enabled = customLyricsCheckbox.state == .on
        if !enabled {
            let hasAnyLyrics = !lyricsTextView.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || draft?.track.hasLyrics == true
            guard hasAnyLyrics else {
                recordUndo("Turn Off Custom Lyrics")
                draft?.track.customLyrics = false
                draft?.track.hasLyrics = false
                dirtyFields.insert(.customLyrics)
                lyricsTextView.isEditable = false
                updateLyricsEmptyState()
                return
            }
            guard let window else { return }
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = isMultiEdit
                ? "Turning off custom lyrics will remove the custom lyrics from these songs."
                : "Turning off custom lyrics will remove the custom lyrics from this song."
            alert.informativeText = "Are you sure you want to remove the custom lyrics?"
            let removeBtn = alert.addButton(withTitle: "Remove Custom Lyrics")
            if #available(macOS 11, *) {
                removeBtn.hasDestructiveAction = true
            }
            let cancelBtn = alert.addButton(withTitle: "Cancel")
            cancelBtn.keyEquivalent = "\u{1b}"
            alert.beginSheetModal(for: window) { [weak self] response in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if response == .alertFirstButtonReturn {
                        self.recordUndo("Remove Custom Lyrics")
                        self.lyricsTextView.string = ""
                        self.draft?.track.lyrics = nil
                        self.draft?.track.customLyrics = false
                        self.draft?.track.hasLyrics = false
                        self.dirtyFields.insert(.lyrics)
                        self.dirtyFields.insert(.customLyrics)
                        self.lyricsTextView.isEditable = false
                        self.updateLyricsEmptyState()
                    } else {
                        self.customLyricsCheckbox.state = .on
                        self.draft?.track.customLyrics = true
                        self.lyricsTextView.isEditable = true
                        self.updateLyricsEmptyState()
                    }
                }
            }
            return
        }
        recordUndo("Enable Custom Lyrics")
        draft?.track.customLyrics = true
        dirtyFields.insert(.customLyrics)
        lyricsTextView.isEditable = true
        updateLyricsEmptyState()
        window?.makeFirstResponder(lyricsTextView)
    }

    func updateLyricsEmptyState() {
        let isCustomOn = (customLyricsCheckbox.state == .on)
        lyricsEmptyStateView.isHidden = isCustomOn
        lyricsScrollView?.isHidden = !isCustomOn
    }

    @objc func favoriteClicked() {
        guard var d = draft else { return }
        recordUndo("Toggle Favorite")
        d.track.isFavorite = !(d.track.isFavorite ?? false)
        draft = d
        dirtyFields.insert(.favorite)
        updateRatingAndFavorite()
    }

    @objc func resetPlayCountClicked() {
        recordUndo("Reset Play Count")
        draft?.resetPlayCount = true
        dirtyFields.insert(.resetPlayCount)
        updatePlayCountLabel()
    }

    @objc func detailsFieldChanged(_ sender: NSTextField) {
        syncFieldToDraft(sender)
    }

    /// Stores the track's section in `IPPM_SECTION` without overwriting true genres like Baroque or Film Score.
    @objc func sectionChanged() {
        let index = sectionControl.selectedSegment
        guard MusicSection.allCases.indices.contains(index), draft != nil else { return }
        recordUndo("Change Section")
        let section = MusicSection.allCases[index]
        draft?.track.section = section
        dirtyFields.insert(.section)
    }

    /// Shows the track's resolved section (explicit `IPPM_SECTION`, or legacy genre/compilation fallback).
    func refreshSectionControl() {
        guard let track = draft?.track else { sectionControl.selectedSegment = -1; return }
        if isMultiEdit, compilationCheckbox.state == .mixed && track.section == nil {
            sectionControl.selectedSegment = -1
            return
        }
        let section = MusicSection.resolve(explicit: track.section, genre: track.genre, compilation: track.compilation)
        sectionControl.selectedSegment = MusicSection.allCases.firstIndex(of: section) ?? -1
    }

    @objc func detailsCheckboxChanged() {
        recordUndo("Change Details")
        if showComposerCheckbox.state != .mixed {
            draft?.track.showComposerInAllViews = showComposerCheckbox.state == .on
            dirtyFields.insert(.showComposer)
        }
        if compilationCheckbox.state != .mixed {
            draft?.track.compilation = compilationCheckbox.state == .on
            dirtyFields.insert(.compilation)
            refreshSectionControl()
        }
    }

    @objc func optionsChanged() {
        guard var d = draft else { return }
        recordUndo("Change Options")
        switch mediaKindPopup.titleOfSelectedItem {
        case "Podcast": d.track.kind = .podcast
        case "Audiobook": d.track.kind = .audiobook
        case "Video": d.track.kind = .video
        default: d.track.kind = .song
        }
        dirtyFields.insert(.mediaKind)
        if startCheckbox.state != .mixed {
            d.hasStartTime = startCheckbox.state == .on
            startTimeField.isEnabled = d.hasStartTime
            dirtyFields.insert(.startTime)
        }
        if stopCheckbox.state != .mixed {
            d.hasStopTime = stopCheckbox.state == .on
            stopTimeField.isEnabled = d.hasStopTime
            dirtyFields.insert(.stopTime)
        }
        if rememberPositionCheckbox.state != .mixed {
            d.track.rememberPlaybackPosition = rememberPositionCheckbox.state == .on
            dirtyFields.insert(.rememberPosition)
        }
        if skipShufflingCheckbox.state != .mixed {
            d.track.skipWhenShuffling = skipShufflingCheckbox.state == .on
            dirtyFields.insert(.skipShuffling)
        }
        let eq = eqPopup.titleOfSelectedItem ?? "None"
        d.track.eqPreset = (eq == "None") ? nil : eq
        dirtyFields.insert(.eqPreset)
        draft = d
    }

    @objc func optionsTimeEdited() {
        guard var d = draft else { return }
        let before = captureSnapshot()
        let duration = max(0, d.track.durationMs)
        var changed = false
        if let parsedStart = Self.parseTimeMs(startTimeField.stringValue) {
            let clampedStart = max(0, min(parsedStart, duration))
            if clampedStart != d.startTimeMs { changed = true }
            d.startTimeMs = clampedStart
            dirtyFields.insert(.startTime)
            startTimeField.stringValue = Self.formatTimeMs(d.startTimeMs, thousandths: false)
        }
        if let parsedStop = Self.parseTimeMs(stopTimeField.stringValue) {
            let clampedStop = max(d.startTimeMs, min(parsedStop, duration))
            if clampedStop != d.stopTimeMs { changed = true }
            d.stopTimeMs = clampedStop
            dirtyFields.insert(.stopTime)
            stopTimeField.stringValue = Self.formatTimeMs(d.stopTimeMs, thousandths: true)
        }
        draft = d
        if changed {
            recordUndo("Change Time", from: before)
        }
    }

    @objc func volumeSliderChanged() {
        let before = captureSnapshot()
        if NSApp.currentEvent?.type == .leftMouseDragged {
            if pendingSliderUndoSnapshot == nil {
                pendingSliderUndoSnapshot = before
            }
        } else {
            let snap = pendingSliderUndoSnapshot ?? before
            pendingSliderUndoSnapshot = nil
            recordUndo("Change Volume", from: snap)
        }
        let vol = volumeSlider.integerValue
        draft?.track.volumeAdjustment = (vol == 0) ? nil : vol
        dirtyFields.insert(.volumeAdjustment)
        volumeValueLabel.stringValue = vol == 0 ? "None" : "\(vol > 0 ? "+" : "")\(vol)%"
    }

    @objc func textDidChangeNotification(_ notification: Notification) {
        guard let obj = notification.object as? NSControl else { return }
        syncFieldToDraft(obj)
    }

    func syncFieldToDraft(_ control: NSControl) {
        guard var d = draft else { return }
        switch control {
        case songField:
            d.track.title = songField.stringValue
            sortNameField.stringValue = songField.stringValue
            dirtyFields.insert(.title)
        case sortNameField:
            d.track.title = sortNameField.stringValue
            songField.stringValue = sortNameField.stringValue
            dirtyFields.insert(.title)
        case artistField:
            d.track.artist = artistField.stringValue.isEmpty ? nil : artistField.stringValue
            sortArtistField.stringValue = artistField.stringValue
            dirtyFields.insert(.artist)
        case sortArtistField:
            d.track.artist = sortArtistField.stringValue.isEmpty ? nil : sortArtistField.stringValue
            artistField.stringValue = sortArtistField.stringValue
            dirtyFields.insert(.artist)
        case albumField:
            d.track.album = albumField.stringValue.isEmpty ? nil : albumField.stringValue
            sortAlbumField.stringValue = albumField.stringValue
            dirtyFields.insert(.album)
        case sortAlbumField:
            d.track.album = sortAlbumField.stringValue.isEmpty ? nil : sortAlbumField.stringValue
            albumField.stringValue = sortAlbumField.stringValue
            dirtyFields.insert(.album)
        case albumArtistField:
            d.track.albumArtist = albumArtistField.stringValue.isEmpty ? nil : albumArtistField.stringValue
            sortAlbumArtistField.stringValue = albumArtistField.stringValue
            dirtyFields.insert(.albumArtist)
        case sortAlbumArtistField:
            d.track.albumArtist = sortAlbumArtistField.stringValue.isEmpty ? nil : sortAlbumArtistField.stringValue
            albumArtistField.stringValue = sortAlbumArtistField.stringValue
            dirtyFields.insert(.albumArtist)
        case composerField:
            d.track.composer = composerField.stringValue.isEmpty ? nil : composerField.stringValue
            sortComposerField.stringValue = composerField.stringValue
            dirtyFields.insert(.composer)
        case sortComposerField:
            d.track.composer = sortComposerField.stringValue.isEmpty ? nil : sortComposerField.stringValue
            composerField.stringValue = sortComposerField.stringValue
            dirtyFields.insert(.composer)
        case groupingField:
            d.track.grouping = groupingField.stringValue.isEmpty ? nil : groupingField.stringValue
            dirtyFields.insert(.grouping)
        case genreCombo:
            d.track.genre = genreCombo.stringValue.isEmpty ? nil : genreCombo.stringValue
            dirtyFields.insert(.genre)
            refreshSectionControl()
        case yearField:
            d.track.year = Int(yearField.stringValue) ?? 0
            dirtyFields.insert(.year)
        case trackNumField:
            d.track.trackNumber = Int(trackNumField.stringValue) ?? 0
            dirtyFields.insert(.trackNumber)
        case trackTotalField:
            d.track.trackCount = Int(trackTotalField.stringValue) ?? 0
            dirtyFields.insert(.trackCount)
        case discNumField:
            d.track.discNumber = Int(discNumField.stringValue) ?? 0
            dirtyFields.insert(.discNumber)
        case discTotalField:
            d.track.discCount = Int(discTotalField.stringValue) ?? 0
            dirtyFields.insert(.discCount)
        case bpmField:
            d.track.bpm = Int(bpmField.stringValue) ?? 0
            dirtyFields.insert(.bpm)
        case sortNameAsField:
            d.track.sortTitle = sortNameAsField.stringValue.isEmpty ? nil : sortNameAsField.stringValue
            dirtyFields.insert(.sortTitle)
        case sortAlbumAsField:
            d.track.sortAlbum = sortAlbumAsField.stringValue.isEmpty ? nil : sortAlbumAsField.stringValue
            dirtyFields.insert(.sortAlbum)
        case sortAlbumArtistAsField:
            d.track.sortAlbumArtist = sortAlbumArtistAsField.stringValue.isEmpty ? nil : sortAlbumArtistAsField.stringValue
            dirtyFields.insert(.sortAlbumArtist)
        case sortArtistAsField:
            d.track.sortArtist = sortArtistAsField.stringValue.isEmpty ? nil : sortArtistAsField.stringValue
            dirtyFields.insert(.sortArtist)
        case sortComposerAsField:
            d.track.sortComposer = sortComposerAsField.stringValue.isEmpty ? nil : sortComposerAsField.stringValue
            dirtyFields.insert(.sortComposer)
        default:
            break
        }
        draft = d
        updateHeader()
        updateSortingPlaceholders()
    }

    func commitTextViewsToDraft() {
        guard var d = draft else { return }
        let comment = commentsTextView.string
        if !isMultiEdit || comment != (sharedValue(multiTracks) { $0.comment ?? "" } ?? "") {
            d.track.comment = comment.isEmpty ? nil : comment
            dirtyFields.insert(.comments)
        }
        let lyrics = lyricsTextView.string
        if !isMultiEdit || lyrics != (sharedValue(multiTracks) { $0.lyrics ?? "" } ?? "") {
            d.track.lyrics = lyrics.isEmpty ? nil : lyrics
            dirtyFields.insert(.lyrics)
        }
        if customLyricsCheckbox.state != .mixed {
            d.track.customLyrics = customLyricsCheckbox.state == .on
        }
        draft = d
        optionsTimeEdited()
    }
}
#endif
