#if canImport(AppKitBackend)
import AppKit
import AppLogic
import AudioToolbox
import AVFoundation
import Foundation
import iPodKit
import LibraryKit
import UniformTypeIdentifiers

extension MetadataEditorWindowController {
    // MARK: - Loading & Populating

    func loadCurrentTrack(animateArtwork: Bool = false) {
        guard rows.indices.contains(currentIndex) else { return }
        let previousArtKey = (draft?.artworksModified == false) ? draft?.track.artworkKey : nil
        let previousArtData = draft?.artworks.first?.data
        let previousHadArt = !(draft?.artworks.isEmpty ?? true)

        let row = rows[currentIndex]
        let track = UUID(uuidString: row.id).flatMap { edits?.track(id: $0) } ?? fallbackTrack(from: row)
        multiTracks = [track]
        multiArtworkByTrackID.removeAll()
        dirtyFields.removeAll()
        editorUndoManager.removeAllActions()
        pendingControlUndoSnapshot = nil
        pendingTextViewUndoSnapshot = nil
        pendingSliderUndoSnapshot = nil
        artworkLoadTask?.cancel()
        fileInspectTask?.cancel()
        lookupTask?.cancel()
        lyricsTask?.cancel()
        inspectedTrackID = nil
        headerArtworkControl.clearSelection()
        artworkDropBox.clearSelection()
        resetMultiEditPlaceholders()

        errorLabel.isHidden = true
        errorLabel.stringValue = ""
        artworkDropBox.clearSelection()
        populateGenres()

        if let prefetched = prefetchedArtworks[track.id] {
            let sameCover = Self.isSameCover(
                previousKey: previousArtKey,
                previousData: previousArtData,
                previousHadArt: previousHadArt,
                nextKey: track.artworkKey,
                nextSlots: prefetched
            )
            let shouldFadeNow = animateArtwork && !sameCover
            draft = MetadataDraft(track: track, artworks: prefetched)
            populateAllFields(animateArtwork: shouldFadeNow, refreshArtwork: true)
            updateHeader(includeArtwork: false)
        } else if let cachedImage = cachedArtworkImage(for: track.artworkKey) {
            let sameKey = previousHadArt
                && !(previousArtKey ?? "").isEmpty
                && previousArtKey == track.artworkKey
            let shouldFadeNow = animateArtwork && !sameKey
            draft = MetadataDraft(track: track, artworkImage: cachedImage)
            populateAllFields(animateArtwork: shouldFadeNow, refreshArtwork: true)
            updateHeader(includeArtwork: false)
            loadArtworkAsyncIfNeeded(
                for: track,
                previousArtworkKey: previousArtKey,
                previousArtworkData: previousArtData,
                previousHadArt: previousHadArt,
                hadSyncDisplay: true,
                animateIfDifferent: false
            )
        } else {
            draft = MetadataDraft(track: track, artworkImage: nil)
            // When stepping between tracks and artwork isn't preloaded yet, defer the artwork view update
            // until async decoding completes so we never crossfade through a transient placeholder frame.
            populateAllFields(animateArtwork: false, refreshArtwork: !animateArtwork)
            updateHeader(includeArtwork: false)
            loadArtworkAsyncIfNeeded(
                for: track,
                previousArtworkKey: previousArtKey,
                previousArtworkData: previousArtData,
                previousHadArt: previousHadArt,
                hadSyncDisplay: false,
                animateIfDifferent: animateArtwork
            )
        }

        updateVisibleTabButtons()
        updateNavButtons()
        updateBottomBarVisibility()
        if selectedTab == .file {
            inspectFileTechnicalDetails(for: track)
        }
        scheduleArtworkPrefetch()
    }

    func loadMultipleTracks(indices: [Int]) {
        let tracks = indices.compactMap { idx -> LibraryTrack? in
            guard rows.indices.contains(idx) else { return nil }
            let row = rows[idx]
            return UUID(uuidString: row.id).flatMap { edits?.track(id: $0) } ?? fallbackTrack(from: row)
        }
        guard let first = tracks.first else { return }
        multiTracks = tracks
        multiArtworkByTrackID.removeAll()
        dirtyFields.removeAll()
        editorUndoManager.removeAllActions()
        pendingControlUndoSnapshot = nil
        pendingTextViewUndoSnapshot = nil
        pendingSliderUndoSnapshot = nil
        artworkLoadTask?.cancel()
        fileInspectTask?.cancel()
        lookupTask?.cancel()
        lyricsTask?.cancel()
        inspectedTrackID = nil
        headerArtworkControl.clearSelection()
        artworkDropBox.clearSelection()
        resetMultiEditPlaceholders()

        let keys = tracks.map { ($0.artworkKey?.isEmpty == false) ? $0.artworkKey : nil }
        let sharedArtKey = keys.first ?? nil
        let sameArt = keys.allSatisfy { $0 == sharedArtKey }
        let cachedImage = sameArt ? cachedArtworkImage(for: sharedArtKey) : nil
        draft = MetadataDraft(track: first, artworkImage: cachedImage)

        populateGenres()
        populateMultiEditFields(tracks: tracks)
        updateHeader()
        updateVisibleTabButtons()
        updateNavButtons()
        updateBottomBarVisibility()
        if sameArt, sharedArtKey != nil {
            loadArtworkAsyncIfNeeded(for: first)
        }
        if selectedTab == .file {
            switchTab(to: .details, animated: false)
        }
    }

    private func resetMultiEditPlaceholders() {
        let textFields = [
            songField, artistField, albumField, albumArtistField, composerField,
            groupingField, genreCombo, yearField, trackNumField, trackTotalField,
            discNumField, discTotalField, bpmField,
            sortNameField, sortNameAsField, sortAlbumField, sortAlbumAsField,
            sortAlbumArtistField, sortAlbumArtistAsField, sortArtistField, sortArtistAsField,
            sortComposerField, sortComposerAsField, startTimeField, stopTimeField,
        ]
        for field in textFields {
            field.placeholderString = nil
        }
        for box in [showComposerCheckbox, compilationCheckbox, customLyricsCheckbox, startCheckbox, stopCheckbox, rememberPositionCheckbox, skipShufflingCheckbox] {
            box.allowsMixedState = false
        }
    }

    func sharedValue<T: Equatable>(_ tracks: [LibraryTrack], _ keyPath: (LibraryTrack) -> T) -> T? {
        guard let first = tracks.first else { return nil }
        let val = keyPath(first)
        return tracks.dropFirst().allSatisfy { keyPath($0) == val } ? val : nil
    }

    private func applyText(_ field: NSTextField, tracks: [LibraryTrack], _ extract: (LibraryTrack) -> String) {
        if let common = sharedValue(tracks, extract) {
            field.stringValue = common
            field.placeholderString = nil
        } else {
            field.stringValue = ""
            field.placeholderString = "Mixed"
        }
    }

    private func applyCheckbox(_ box: NSButton, tracks: [LibraryTrack], _ extract: (LibraryTrack) -> Bool) {
        if let common = sharedValue(tracks, extract) {
            box.allowsMixedState = false
            box.state = common ? .on : .off
        } else {
            box.allowsMixedState = true
            box.state = .mixed
        }
    }

    func populateMultiEditFields(tracks: [LibraryTrack]) {
        applyText(songField, tracks: tracks) { $0.title }
        applyText(artistField, tracks: tracks) { $0.artist ?? "" }
        applyText(albumField, tracks: tracks) { $0.album ?? "" }
        applyText(albumArtistField, tracks: tracks) { $0.albumArtist ?? "" }
        applyText(composerField, tracks: tracks) { $0.composer ?? "" }
        applyCheckbox(showComposerCheckbox, tracks: tracks) { $0.showComposerInAllViews ?? false }
        applyText(groupingField, tracks: tracks) { $0.grouping ?? "" }
        applyText(genreCombo, tracks: tracks) { $0.genre ?? "" }
        applyText(yearField, tracks: tracks) { $0.year > 0 ? "\($0.year)" : "" }
        applyText(trackNumField, tracks: tracks) { $0.trackNumber > 0 ? "\($0.trackNumber)" : "" }
        applyText(trackTotalField, tracks: tracks) { $0.trackCount > 0 ? "\($0.trackCount)" : "" }
        applyText(discNumField, tracks: tracks) { $0.discNumber > 0 ? "\($0.discNumber)" : "" }
        applyText(discTotalField, tracks: tracks) { $0.discCount > 0 ? "\($0.discCount)" : "" }
        applyCheckbox(compilationCheckbox, tracks: tracks) { $0.compilation }
        if let common = sharedValue(tracks, { MusicSection.resolve(explicit: $0.section, genre: $0.genre, compilation: $0.compilation) }) {
            sectionControl.selectedSegment = MusicSection.allCases.firstIndex(of: common) ?? -1
        } else {
            sectionControl.selectedSegment = -1
        }
        applyText(bpmField, tracks: tracks) { $0.bpm > 0 ? "\($0.bpm)" : "" }
        commentsTextView.string = sharedValue(tracks) { $0.comment ?? "" } ?? ""
        updateCommentsHeight()

        if let commonRating = sharedValue(tracks, { $0.rating }) {
            draft?.track.rating = commonRating
        } else {
            draft?.track.rating = 0
        }
        if let commonFav = sharedValue(tracks, { $0.isFavorite ?? false }) {
            draft?.track.isFavorite = commonFav
        } else {
            draft?.track.isFavorite = false
        }
        updateRatingAndFavorite()
        let totalPlays = tracks.reduce(0) { $0 + $1.playCount }
        playCountLabel.stringValue = "\(totalPlays) (total)"

        refreshArtworkDisplay()

        applyCheckbox(customLyricsCheckbox, tracks: tracks) { $0.customLyrics ?? !($0.lyrics ?? "").isEmpty }
        lyricsTextView.string = sharedValue(tracks) { $0.lyrics ?? "" } ?? ""
        lyricsTextView.isEditable = (customLyricsCheckbox.state == .on)
        updateLyricsEmptyState()

        let allowVideo = tracks.allSatisfy {
            IPodVideo.isVideoFile(URL(fileURLWithPath: $0.path)) || $0.mediaKind == .video
        }
        reloadMediaKindChoices(allowVideo: allowVideo)
        if let commonKind = sharedValue(tracks, { $0.mediaKind }) {
            selectMediaKind(commonKind)
        }
        applyCheckbox(startCheckbox, tracks: tracks) { $0.startTimeMs != nil }
        startTimeField.stringValue = ""
        startTimeField.isEnabled = (startCheckbox.state == .on)
        applyCheckbox(stopCheckbox, tracks: tracks) { $0.stopTimeMs != nil }
        stopTimeField.stringValue = ""
        stopTimeField.isEnabled = (stopCheckbox.state == .on)
        applyCheckbox(rememberPositionCheckbox, tracks: tracks) { $0.rememberPlaybackPosition ?? false }
        applyCheckbox(skipShufflingCheckbox, tracks: tracks) { $0.skipWhenShuffling ?? false }

        let vol = sharedValue(tracks) { $0.volumeAdjustment ?? 0 } ?? 0
        volumeSlider.integerValue = vol
        volumeValueLabel.stringValue = vol == 0 ? "None" : "\(vol > 0 ? "+" : "")\(vol)%"

        let eq = sharedValue(tracks) { $0.eqPreset ?? "None" } ?? "None"
        eqPopup.selectItem(withTitle: eqPopup.item(withTitle: eq) != nil ? eq : "None")

        applyText(sortNameField, tracks: tracks) { $0.title }
        applyText(sortNameAsField, tracks: tracks) { $0.sortTitle ?? "" }
        applyText(sortAlbumField, tracks: tracks) { $0.album ?? "" }
        applyText(sortAlbumAsField, tracks: tracks) { $0.sortAlbum ?? "" }
        applyText(sortAlbumArtistField, tracks: tracks) { $0.albumArtist ?? "" }
        applyText(sortAlbumArtistAsField, tracks: tracks) { $0.sortAlbumArtist ?? "" }
        applyText(sortArtistField, tracks: tracks) { $0.artist ?? "" }
        applyText(sortArtistAsField, tracks: tracks) { $0.sortArtist ?? "" }
        applyText(sortComposerField, tracks: tracks) { $0.composer ?? "" }
        applyText(sortComposerAsField, tracks: tracks) { $0.sortComposer ?? "" }
    }

    private func populateGenres() {
        if cachedGenres == nil {
            let genres = edits?.genres ?? []
            cachedGenres = genres
            genreCombo.removeAllItems()
            if !genres.isEmpty {
                genreCombo.addItems(withObjectValues: genres)
            }
        }
    }

    func fallbackTrack(from row: TrackRow) -> LibraryTrack {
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

    func populateAllFields(animateArtwork: Bool = false, refreshArtwork: Bool = true) {
        guard let draft else { return }
        let t = draft.track

        // Details
        songField.stringValue = t.title
        artistField.stringValue = t.artist ?? ""
        albumField.stringValue = t.album ?? ""
        albumArtistField.stringValue = t.albumArtist ?? ""
        composerField.stringValue = t.composer ?? ""
        showComposerCheckbox.state = (t.showComposerInAllViews ?? false) ? .on : .off
        groupingField.stringValue = t.grouping ?? ""
        genreCombo.stringValue = t.genre ?? ""
        yearField.stringValue = t.year > 0 ? "\(t.year)" : ""
        trackNumField.stringValue = t.trackNumber > 0 ? "\(t.trackNumber)" : ""
        trackTotalField.stringValue = t.trackCount > 0 ? "\(t.trackCount)" : ""
        discNumField.stringValue = t.discNumber > 0 ? "\(t.discNumber)" : ""
        discTotalField.stringValue = t.discCount > 0 ? "\(t.discCount)" : ""
        compilationCheckbox.state = t.compilation ? .on : .off
        refreshSectionControl()
        bpmField.stringValue = t.bpm > 0 ? "\(t.bpm)" : ""
        commentsTextView.string = t.comment ?? ""
        updateCommentsHeight()
        updateRatingAndFavorite()
        updatePlayCountLabel()

        // Artwork
        if refreshArtwork {
            refreshArtworkDisplay(animated: animateArtwork)
        }

        // Lyrics
        let customLyrics = t.customLyrics ?? (t.lyrics != nil && !t.lyrics!.isEmpty)
        customLyricsCheckbox.state = customLyrics ? .on : .off
        lyricsTextView.string = t.lyrics ?? ""
        lyricsTextView.isEditable = customLyrics
        updateLyricsEmptyState()

        // Options
        let allowVideo = IPodVideo.isVideoFile(URL(fileURLWithPath: t.path)) || t.mediaKind == .video
        reloadMediaKindChoices(allowVideo: allowVideo)
        selectMediaKind(t.mediaKind)
        startCheckbox.state = draft.hasStartTime ? .on : .off
        startTimeField.stringValue = Self.formatTimeMs(draft.startTimeMs, thousandths: false)
        startTimeField.isEnabled = draft.hasStartTime

        stopCheckbox.state = draft.hasStopTime ? .on : .off
        stopTimeField.stringValue = Self.formatTimeMs(draft.stopTimeMs, thousandths: true)
        stopTimeField.isEnabled = draft.hasStopTime

        rememberPositionCheckbox.state = (t.rememberPlaybackPosition ?? false) ? .on : .off
        skipShufflingCheckbox.state = (t.skipWhenShuffling ?? false) ? .on : .off

        let vol = t.volumeAdjustment ?? 0
        volumeSlider.integerValue = vol
        volumeValueLabel.stringValue = vol == 0 ? "None" : "\(vol > 0 ? "+" : "")\(vol)%"

        let eq = t.eqPreset ?? "None"
        if eqPopup.item(withTitle: eq) != nil {
            eqPopup.selectItem(withTitle: eq)
        } else {
            eqPopup.selectItem(withTitle: "None")
        }

        // Sorting
        sortNameField.stringValue = t.title
        sortNameAsField.stringValue = t.sortTitle ?? ""
        sortAlbumField.stringValue = t.album ?? ""
        sortAlbumAsField.stringValue = t.sortAlbum ?? ""
        sortAlbumArtistField.stringValue = t.albumArtist ?? ""
        sortAlbumArtistAsField.stringValue = t.sortAlbumArtist ?? ""
        sortArtistField.stringValue = t.artist ?? ""
        sortArtistAsField.stringValue = t.sortArtist ?? ""
        sortComposerField.stringValue = t.composer ?? ""
        sortComposerAsField.stringValue = t.sortComposer ?? ""
        updateSortingPlaceholders()
    }

    func reloadMediaKindChoices(allowVideo: Bool) {
        let selected = mediaKindPopup.titleOfSelectedItem
        mediaKindPopup.removeAllItems()
        var titles = ["Music", "Podcast", "Audiobook"]
        if allowVideo { titles.append("Video") }
        mediaKindPopup.addItems(withTitles: titles)
        if let selected, titles.contains(selected) {
            mediaKindPopup.selectItem(withTitle: selected)
        }
    }

    private func selectMediaKind(_ kind: MediaKind) {
        switch kind {
        case .song: mediaKindPopup.selectItem(withTitle: "Music")
        case .podcast: mediaKindPopup.selectItem(withTitle: "Podcast")
        case .audiobook: mediaKindPopup.selectItem(withTitle: "Audiobook")
        case .video:
            if mediaKindPopup.item(withTitle: "Video") != nil {
                mediaKindPopup.selectItem(withTitle: "Video")
            }
        }
    }

    func updateHeader(animatedArtwork: Bool = false, includeArtwork: Bool = true) {
        if isMultiEdit {
            headerTitleLabel.stringValue = "Multiple Items"
            headerArtistLabel.stringValue = "\(multiTracks.count) songs"
            headerAlbumLabel.stringValue = ""
            if includeArtwork {
                headerArtworkControl.setImage(draft?.customArtworkImage ?? placeholderArtworkImage(size: 86), animated: animatedArtwork)
            }
            return
        }
        guard let draft else { return }
        let t = draft.track
        headerTitleLabel.stringValue = t.title.isEmpty ? "Untitled" : t.title
        headerArtistLabel.stringValue = t.artist ?? ""
        headerAlbumLabel.stringValue = t.album ?? ""
        if includeArtwork {
            headerArtworkControl.setImage(draft.customArtworkImage ?? placeholderArtworkImage(size: 86), animated: animatedArtwork)
        }
    }

    func updateSortingPlaceholders() {
        guard !isMultiEdit else { return }
        sortNameAsField.placeholderString = sortNameField.stringValue
        sortAlbumAsField.placeholderString = sortAlbumField.stringValue
        sortAlbumArtistAsField.placeholderString = sortAlbumArtistField.stringValue
        sortArtistAsField.placeholderString = sortArtistField.stringValue
        sortComposerAsField.placeholderString = sortComposerField.stringValue
    }

    func updateRatingAndFavorite() {
        guard let draft else { return }
        ratingControl.rating = draft.track.rating
        let isFav = draft.track.isFavorite ?? false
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

    func updatePlayCountLabel() {
        guard let draft else { return }
        let count = draft.resetPlayCount ? 0 : draft.track.playCount
        if !draft.resetPlayCount, let last = draft.track.lastPlayed {
            playCountLabel.stringValue = "\(count)  (Last played: \(Self.mediumDateFormatter.string(from: last)))"
        } else {
            playCountLabel.stringValue = "\(count)"
        }
    }

    // MARK: - File Technical Info (MUS-31, off main thread)

    func inspectFileTechnicalDetails(for track: LibraryTrack) {
        fileInspectTask?.cancel()
        inspectedTrackID = track.id
        fileKindLabel.stringValue = Self.kindDescription(for: track.fileExtension)
        fileDurationLabel.stringValue = Self.formatTimeMs(track.durationMs, thousandths: false)
        fileSizeLabel.stringValue = track.fileSize > 0 ? ByteCountFormatter.string(fromByteCount: track.fileSize, countStyle: .file) : ""
        fileBitRateLabel.stringValue = track.bitrate > 0 ? "\(track.bitrate) kbps" : ""
        fileSampleRateLabel.stringValue = track.sampleRate > 0 ? String(format: "%.3f kHz", Double(track.sampleRate) / 1000.0) : ""
        fileChannelsLabel.stringValue = ""
        let vol = track.volumeAdjustment ?? 0
        fileVolumeLabel.stringValue = vol == 0 ? "" : "\(vol > 0 ? "+" : "")\(vol)%"
        fileID3Label.stringValue = ""
        fileID3Label.isHidden = true
        fileID3RowTitle.isHidden = true
        fileEncodedWithLabel.stringValue = ""
        fileFormatLabel.stringValue = ""

        fileDateModifiedLabel.stringValue = track.dateModified.map { Self.mediumDateFormatter.string(from: $0) } ?? ""
        fileDateAddedLabel.stringValue = Self.mediumDateFormatter.string(from: track.dateAdded)
        filePathControl.url = track.path.isEmpty ? nil : URL(fileURLWithPath: track.path)

        let path = track.path
        guard !path.isEmpty else { return }
        fileInspectTask = Task { [weak self] in
            let info = await Task.detached(priority: .utility) {
                await Self.readAudioFileInfo(at: path)
            }.value
            guard !Task.isCancelled, let self else { return }
            if let channels = info.channels { self.fileChannelsLabel.stringValue = channels }
            if let format = info.format { self.fileFormatLabel.stringValue = format }
            if let id3 = info.id3Tag {
                self.fileID3Label.stringValue = id3
                self.fileID3Label.isHidden = false
                self.fileID3RowTitle.isHidden = false
            }
            if let encoder = info.encodedWith { self.fileEncodedWithLabel.stringValue = encoder }
            if let modified = info.dateModified { self.fileDateModifiedLabel.stringValue = Self.mediumDateFormatter.string(from: modified) }
            if let size = info.fileSize, size > 0 {
                self.fileSizeLabel.stringValue = ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
            }
        }
    }

    private struct FileInfo {
        var channels: String?
        var format: String?
        var id3Tag: String?
        var encodedWith: String?
        var dateModified: Date?
        var fileSize: Int64?
    }

    private static func readAudioFileInfo(at path: String) async -> FileInfo {
        var info = FileInfo()
        let url = URL(fileURLWithPath: path)
        if let attrs = try? FileManager.default.attributesOfItem(atPath: path) {
            info.dateModified = attrs[.modificationDate] as? Date
            if let num = attrs[.size] as? NSNumber { info.fileSize = num.int64Value }
        }
        // Check ID3v2 header
        if let handle = try? FileHandle(forReadingFrom: url) {
            defer { try? handle.close() }
            if let header = try? handle.read(upToCount: 5),
               header.count >= 4,
               header[0] == 0x49, header[1] == 0x44, header[2] == 0x33 {
                info.id3Tag = "v2.\(header[3])"
            }
        }

        let asset = AVURLAsset(url: url)
        if #available(macOS 12, *) {
            if let tracks = try? await asset.loadTracks(withMediaType: .audio), let first = tracks.first,
               let descs = try? await first.load(.formatDescriptions), let desc = descs.first {
                if let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee {
                    switch asbd.mChannelsPerFrame {
                    case 1: info.channels = "Mono"
                    case 2: info.channels = "Stereo"
                    case let n where n > 2: info.channels = "\(n) channels"
                    default: break
                    }
                    var asbdCopy = asbd
                    var nameSize: UInt32 = 0
                    var cfName: Unmanaged<CFString>?
                    let propSize = UInt32(MemoryLayout<CFString?>.size)
                    if AudioFormatGetPropertyInfo(kAudioFormatProperty_FormatName, UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &asbdCopy, &nameSize) == noErr {
                        var mutablePropSize = propSize
                        if AudioFormatGetProperty(kAudioFormatProperty_FormatName, UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &asbdCopy, &mutablePropSize, &cfName) == noErr,
                           let str = cfName?.takeRetainedValue() as String? {
                            info.format = str
                        }
                    }
                }
            }

            if let metadata = try? await asset.load(.metadata) {
                for item in metadata {
                    let keyStr = (item.commonKey?.rawValue ?? "") + " " + (item.identifier?.rawValue ?? "")
                    if keyStr.localizedCaseInsensitiveContains("encoder") || keyStr.contains("TSSE") || keyStr.contains("too") {
                        if let val = try? await item.load(.stringValue), !val.isEmpty {
                            info.encodedWith = val
                            break
                        }
                    }
                }
            }
        }
        return info
    }

    private static func kindDescription(for ext: String) -> String {
        let lower = ext.lowercased()
        switch lower {
        case "mp3": return "MPEG audio file"
        case "m4a", "aac": return "Apple MPEG-4 audio"
        case "flac": return "FLAC audio file"
        case "wav": return "Waveform audio"
        case "aiff", "aif": return "AIFF audio"
        case "alac": return "Apple Lossless audio"
        default:
            if #available(macOS 11, *), let type = UTType(filenameExtension: lower), let desc = type.localizedDescription {
                return desc
            }
            return lower.isEmpty ? "Audio file" : "\(lower.uppercased()) audio file"
        }
    }
}
#endif
