#if canImport(AppKitBackend)
import AppKit
import AppLogic
import Foundation
import LibraryKit

extension MetadataEditorWindowController {
    // MARK: - Opening songs

    func song(at index: Int) -> LibraryTrack? {
        guard rows.indices.contains(index) else { return nil }
        let row = rows[index]
        return UUID(uuidString: row.id).flatMap { edits?.track(id: $0) } ?? fallbackTrack(from: row)
    }

    func loadCurrentTrack(animateArtwork: Bool = false) {
        guard let track = song(at: currentIndex) else { return }
        let previous = draft
        startEditing([track])

        let prefetched = prefetchedArtworks[track.id]
        let known = prefetched ?? cachedArtworkImage(for: track.artworkKey).map { [Draft.Picture(data: nil, image: $0)] }
        draft = Draft([track], pictures: known ?? [])
        // When stepping between tracks and artwork isn't preloaded yet, defer the artwork view update
        // until async decoding completes so we never crossfade through a transient placeholder frame.
        populateAllFields(animateArtwork: animateArtwork && known != nil && !draft.hasSameCover(as: previous),
                          refreshArtwork: known != nil || !animateArtwork)
        if prefetched == nil {
            loadArtwork(for: track, comparedTo: previous, isShown: known != nil, animated: animateArtwork)
        }
        finishOpening()
        if selectedTab == .file { inspectFileTechnicalDetails(for: track) }
        scheduleArtworkPrefetch()
    }

    func loadMultipleTracks(indices: [Int]) {
        let tracks = indices.compactMap(song(at:))
        guard let first = tracks.first else { return }
        startEditing(tracks)

        draft = Draft(tracks)
        let key = draft.shared { $0.artworkKey?.isEmpty == false ? $0.artworkKey : nil } ?? nil
        if let image = cachedArtworkImage(for: key) { draft.show([.init(data: nil, image: image)]) }
        populateAllFields()
        finishOpening()
        if key != nil { loadArtwork(for: first) }
        if selectedTab == .file { switchTab(to: .details, animated: false) }
    }

    /// Forgets everything about the songs edited before.
    private func startEditing(_ tracks: [LibraryTrack]) {
        editorUndoManager.removeAllActions()
        pendingUndo = nil
        pendingSliderUndo = nil
        artworkLoadTask?.cancel()
        fileInspectTask?.cancel()
        lookupTask?.cancel()
        lyricsTask?.cancel()
        inspectedTrackID = nil
        headerArtworkControl.clearSelection()
        artworkDropBox.clearSelection()
        say(nil)
        populateGenres()
    }

    private func finishOpening() {
        updateVisibleTabButtons()
        updateNavButtons()
        updateBottomBarVisibility()
    }

    private func populateGenres() {
        guard cachedGenres == nil else { return }
        let genres = edits?.genres ?? []
        cachedGenres = genres
        genreCombo.removeAllItems()
        genreCombo.addItems(withObjectValues: genres)
    }

    private func fallbackTrack(from row: TrackRow) -> LibraryTrack {
        LibraryTrack(
            id: UUID(uuidString: row.id) ?? UUID(),
            path: row.path ?? "",
            title: row.title,
            artist: row.artist.isEmpty ? nil : row.artist,
            album: row.album.isEmpty ? nil : row.album,
            year: Int(row.year) ?? 0,
            trackNumber: Int(row.number) ?? 0,
            fileExtension: URL(fileURLWithPath: row.path ?? "").pathExtension,
            hasLyrics: row.hasLyrics,
            isFavorite: row.isFavorite,
            dateAdded: row.dateAdded ?? Date(),
            artworkKey: row.artworkKey
        )
    }

    // MARK: - Showing the draft

    /// Shows the whole draft. What the songs don't share reads "Mixed".
    func populateAllFields(animateArtwork: Bool = false, refreshArtwork: Bool = true) {
        for (field, text) in textFields { show(text, in: field) }
        updateSortingPlaceholders()
        updateSwitches()

        commentsTextView.string = draft.text(.comment) ?? ""
        updateCommentsHeight()
        lyricsTextView.string = draft.text(.lyrics) ?? ""

        refreshSectionControl()
        mediaKindPopup.removeAllItems()
        mediaKindPopup.addItems(withTitles: draft.kinds.map(\.title))
        mediaKindPopup.selectItem(at: draft.kind.flatMap { draft.kinds.firstIndex(of: $0) } ?? -1)
        eqPopup.selectItem(at: draft.equalizer.flatMap { Draft.equalizers.firstIndex(of: $0) } ?? -1)
        volumeSlider.integerValue = draft.volume ?? 0
        volumeValueLabel.stringValue = draft.volumeText

        updateRatingAndFavorite()
        playCountLabel.stringValue = draft.playsText
        if refreshArtwork { refreshArtworkDisplay(animated: animateArtwork) }
        updateHeader()
    }

    private func show(_ text: Draft.Text, in field: NSTextField) {
        let value = draft.text(text)
        field.stringValue = value ?? ""
        field.placeholderString = value == nil ? "Mixed" : nil
    }

    /// The other field showing the same text follows the one being typed in.
    func updateTwin(of field: NSTextField, _ text: Draft.Text) {
        for twin in textFields where twin.text == text && twin.field !== field { show(text, in: twin.field) }
    }

    func updateSwitches() {
        for (box, option) in switches {
            let isOn = draft.isOn(option)
            box.allowsMixedState = isOn == nil
            box.state = isOn.map { $0 ? .on : .off } ?? .mixed
        }
        startTimeField.stringValue = draft.startText
        startTimeField.isEnabled = startCheckbox.state == .on
        stopTimeField.stringValue = draft.stopText
        stopTimeField.isEnabled = stopCheckbox.state == .on
        lyricsTextView.isEditable = customLyricsCheckbox.state == .on
        updateLyricsEmptyState()
    }

    func updateHeader() {
        let header = draft.header
        headerTitleLabel.stringValue = header.title
        headerArtistLabel.stringValue = header.artist
        headerAlbumLabel.stringValue = header.album
    }

    func updateSortingPlaceholders() {
        guard !isMultiEdit else { return }
        for (field, text) in [(sortNameAsField, Draft.Text.title), (sortAlbumAsField, .album), (sortAlbumArtistAsField, .albumArtist),
                              (sortArtistAsField, .artist), (sortComposerAsField, .composer)] {
            field.placeholderString = draft.text(text)
        }
    }

    /// The section saved in the songs, or the one their genre stands for.
    func refreshSectionControl() {
        sectionControl.selectedSegment = draft.section.flatMap { MusicSection.allCases.firstIndex(of: $0) } ?? -1
    }

    func updateLyricsEmptyState() {
        let isCustomOn = customLyricsCheckbox.state == .on
        lyricsEmptyStateView.isHidden = isCustomOn
        lyricsScrollView?.isHidden = !isCustomOn
    }

    func updateRatingAndFavorite() {
        ratingControl.rating = draft.rating
        let isFav = draft.isFavorite
        let iconBase = AppModel.shared.appearance.favoriteIcon == .star ? "star" : "heart"
        let symbol = isFav ? "\(iconBase).fill" : iconBase
        let dark = window?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if #available(macOS 11, *) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            headerFavoriteButton.title = ""
            headerFavoriteButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Favorite")?.withSymbolConfiguration(cfg)
        } else {
            headerFavoriteButton.title = isFav ? "♥" : "♡"
        }
        headerFavoriteButton.contentTintColor = isFav ? .controlAccentColor : .secondaryLabelColor
        headerFavoriteButton.circleFillColor = dark
            ? NSColor.white.withAlphaComponent(0.08)
            : NSColor.black.withAlphaComponent(0.06)
    }

    /// A short message at the bottom of the window; nil removes it.
    func say(_ message: String?) {
        errorLabel.textColor = .secondaryLabelColor
        errorLabel.stringValue = message ?? ""
        errorLabel.isHidden = message == nil
    }

    // MARK: - File page

    func inspectFileTechnicalDetails(for track: LibraryTrack) {
        fileInspectTask?.cancel()
        inspectedTrackID = track.id
        filePathControl.url = track.path.isEmpty ? nil : URL(fileURLWithPath: track.path)
        let details = SongFileDetails(track)
        show(details)
        guard !track.path.isEmpty else { return }
        fileInspectTask = Task { [weak self] in
            let read = await details.reading(track.path)
            guard !Task.isCancelled else { return }
            self?.show(read)
        }
    }

    private func show(_ details: SongFileDetails) {
        fileKindLabel.stringValue = details.kind
        fileDurationLabel.stringValue = details.duration
        fileSizeLabel.stringValue = details.size
        fileBitRateLabel.stringValue = details.bitRate
        fileSampleRateLabel.stringValue = details.sampleRate
        fileChannelsLabel.stringValue = details.channels
        fileVolumeLabel.stringValue = details.volume
        fileID3Label.stringValue = details.id3
        fileID3Label.isHidden = details.id3.isEmpty
        fileID3RowTitle.isHidden = details.id3.isEmpty
        fileEncodedWithLabel.stringValue = details.encoder
        fileFormatLabel.stringValue = details.format
        fileDateModifiedLabel.stringValue = details.modified
        fileDateAddedLabel.stringValue = details.added
    }
}
#endif
