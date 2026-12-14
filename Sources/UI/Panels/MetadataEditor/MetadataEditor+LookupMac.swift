import AppLogic
#if canImport(AppKitBackend)
import AppKit
import Foundation
import iPodKit
import LibraryKit
import MediaKit
import MetadataKit
import PluginKit

extension MetadataEditorWindowController {
    @objc func lookupClicked() {
        let extendedLookup = NSApp.currentEvent?.modifierFlags.contains(.option) == true
        performLookup(extendedLookup: extendedLookup)
    }

    @objc private func runStandardLookupMenuItem() {
        performLookup(extendedLookup: false)
    }

    @objc private func runExtendedLookupMenuItem() {
        performLookup(extendedLookup: true)
    }

    func showLookupContextMenu(with event: NSEvent) {
        if isMultiEdit {
            performLookup(extendedLookup: false)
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

    private func performLookup(extendedLookup: Bool) {
        if !isMultiEdit && selectedTab == .lyrics && !extendedLookup {
            performLyricsLookup()
            return
        }
        if isMultiEdit {
            performMultiTrackLookup()
            return
        }
        guard let track = draft?.track else { return }
        lookupTask?.cancel()
        lookupButton.isEnabled = false

        let query = MetadataQuery(
            title: songField.stringValue,
            artist: artistField.stringValue.isEmpty ? nil : artistField.stringValue,
            album: albumField.stringValue.isEmpty ? nil : albumField.stringValue,
            durationMs: track.durationMs,
            filePath: track.path
        )

        lookupTask = Task { @MainActor [weak self] in
            let matches = await MetadataFinderService.shared.search(query: query, forceAllProviders: extendedLookup)
            guard !Task.isCancelled, let self else { return }
            self.lookupButton.isEnabled = true
            self.updateLookupOptionHint(optionPressed: NSApp.currentEvent?.modifierFlags.contains(.option) == true)

            guard let best = matches.first else {
                self.errorLabel.textColor = .secondaryLabelColor
                self.errorLabel.stringValue = "No metadata matches found."
                self.errorLabel.isHidden = false
                PlayerActivityController.shared.notice("No metadata matches found.")
                return
            }

            self.pendingLookupMatches = matches
            if extendedLookup {
                let menu = NSMenu(title: "Extended Metadata Lookup")
                for (idx, match) in matches.prefix(14).enumerated() {
                    let item = NSMenuItem(title: match.summaryLabel, action: #selector(self.lookupMatchSelected(_:)), keyEquivalent: "")
                    item.target = self
                    item.tag = idx
                    menu.addItem(item)
                }
                menu.popUp(positioning: nil, at: NSPoint(x: 0, y: self.lookupButton.bounds.height + 4), in: self.lookupButton)
            } else {
                self.applyLookupMatch(best, allMatches: matches)
            }
        }
    }

    private func performMultiTrackLookup() {
        let tracksSnapshot = multiTracks
        guard tracksSnapshot.count > 1 else { return }
        let expectedIDs = tracksSnapshot.map(\.id)
        lookupTask?.cancel()
        lookupButton.isEnabled = false
        errorLabel.textColor = .secondaryLabelColor
        errorLabel.stringValue = "Looking up \(tracksSnapshot.count) tracks…"
        errorLabel.isHidden = false

        let sharedAlbumOverride = albumField.placeholderString == nil && !albumField.stringValue.isEmpty ? albumField.stringValue : nil
        let sharedArtistOverride = artistField.placeholderString == nil && !artistField.stringValue.isEmpty ? artistField.stringValue : nil
        let fetchLyricsToo = (selectedTab == .lyrics)

        lookupTask = Task { @MainActor [weak self] in
            let workerCount = max(1, min(ProcessInfo.processInfo.activeProcessorCount, tracksSnapshot.count))

            if fetchLyricsToo {
                var lyricsByID: [UUID: LyricsResolver.Resolution] = [:]
                await withTaskGroup(of: (UUID, LyricsResolver.Resolution).self) { group in
                    var iterator = tracksSnapshot.makeIterator()
                    func enqueueNext() {
                        guard let track = iterator.next() else { return }
                        let q = LyricsQuery(
                            title: track.title,
                            artist: track.artist ?? sharedArtistOverride,
                            album: track.album ?? sharedAlbumOverride,
                            durationSeconds: track.durationMs > 0 ? track.durationMs / 1000 : nil
                        )
                        group.addTask(priority: .utility) {
                            let resolver = LyricsResolver(providers: LyricsResolver.defaultChain())
                            let outcome = await resolver.resolve(query: q, rejectNonCJKForCJKQuery: false)
                            return (track.id, outcome)
                        }
                    }
                    for _ in 0..<workerCount { enqueueNext() }
                    for await (id, outcome) in group {
                        lyricsByID[id] = outcome
                        enqueueNext()
                    }
                }
                guard !Task.isCancelled, let self, self.multiTracks.map(\.id) == expectedIDs else { return }
                self.lookupButton.isEnabled = true
                self.updateLookupOptionHint(optionPressed: NSApp.currentEvent?.modifierFlags.contains(.option) == true)

                self.recordUndo("Fetch Lyrics")
                var updated = self.multiTracks
                var foundCount = 0
                for idx in updated.indices {
                    guard let outcome = lyricsByID[updated[idx].id] else { continue }
                    switch outcome {
                    case .matched(.lyrics(let plainText, _, _)):
                        updated[idx].lyrics = plainText
                        updated[idx].customLyrics = true
                        updated[idx].hasLyrics = LyricsText.isReal(plainText)
                        foundCount += 1
                    case .matched(.instrumental):
                        updated[idx].lyrics = nil
                        updated[idx].customLyrics = false
                        updated[idx].hasLyrics = false
                    case .notFound:
                        break
                    }
                }
                self.multiTracks = updated
                self.populateMultiEditFields(tracks: self.multiTracks)
                self.errorLabel.textColor = .secondaryLabelColor
                self.errorLabel.stringValue = foundCount > 0
                    ? "Fetched lyrics for \(foundCount) of \(updated.count) tracks."
                    : "No valid lyrics found."
                self.errorLabel.isHidden = false
                return
            }

            // Resolve metadata per track across active processor count.
            var matchesByID: [UUID: MetadataMatch] = [:]
            var artworkCandidatesByID: [UUID: [URL]] = [:]
            await withTaskGroup(of: (UUID, [MetadataMatch]).self) { group in
                var iterator = tracksSnapshot.makeIterator()
                func enqueueNext() {
                    guard let track = iterator.next() else { return }
                    let q = MetadataQuery(
                        title: track.title,
                        artist: track.artist ?? sharedArtistOverride,
                        album: track.album ?? sharedAlbumOverride,
                        durationMs: track.durationMs,
                        filePath: track.path
                    )
                    group.addTask(priority: .utility) {
                        let matches = await MetadataFinderService.shared.search(query: q, forceAllProviders: false)
                        return (track.id, matches)
                    }
                }
                for _ in 0..<workerCount { enqueueNext() }
                for await (id, matches) in group {
                    if let best = matches.first {
                        matchesByID[id] = best
                        var urls: [URL] = []
                        if let u = best.artworkURL { urls.append(u) }
                        for alt in matches {
                            if let au = alt.artworkURL,
                               (alt.album?.caseInsensitiveCompare(best.album ?? "") == .orderedSame
                                || alt.title.caseInsensitiveCompare(best.title) == .orderedSame),
                               !urls.contains(au) {
                                urls.append(au)
                            }
                        }
                        if !urls.isEmpty { artworkCandidatesByID[id] = urls }
                    }
                    enqueueNext()
                }
            }

            guard !Task.isCancelled, let self, self.multiTracks.map(\.id) == expectedIDs else { return }

            // Deduplicate artwork downloads when tracks share the same candidate artwork URLs.
            var uniqueGroups: [URL: [UUID]] = [:]
            var orderedFirstURLs: [URL] = []
            for (trackID, urls) in artworkCandidatesByID {
                guard let primaryURL = urls.first else { continue }
                if uniqueGroups[primaryURL] == nil { orderedFirstURLs.append(primaryURL) }
                uniqueGroups[primaryURL, default: []].append(trackID)
            }

            var fetchedArtworkByPrimaryURL: [URL: Data] = [:]
            let artWorkers = max(1, min(ProcessInfo.processInfo.activeProcessorCount, orderedFirstURLs.count))
            await withTaskGroup(of: (URL, Data?).self) { group in
                var urlIter = orderedFirstURLs.makeIterator()
                func enqueueArt() {
                    guard let primaryURL = urlIter.next(),
                          let sampleTrackID = uniqueGroups[primaryURL]?.first,
                          let candidates = artworkCandidatesByID[sampleTrackID] else { return }
                    group.addTask(priority: .utility) {
                        let resolved = await MetadataFinderService.shared.fetchFirstWorkingArtwork(from: candidates)
                        return (primaryURL, resolved?.data)
                    }
                }
                for _ in 0..<artWorkers { enqueueArt() }
                for await (url, data) in group {
                    if let data { fetchedArtworkByPrimaryURL[url] = data }
                    enqueueArt()
                }
            }

            guard !Task.isCancelled, self.multiTracks.map(\.id) == expectedIDs else { return }
            self.lookupButton.isEnabled = true
            self.updateLookupOptionHint(optionPressed: NSApp.currentEvent?.modifierFlags.contains(.option) == true)

            guard !matchesByID.isEmpty else {
                self.errorLabel.textColor = .secondaryLabelColor
                self.errorLabel.stringValue = "No metadata matches found."
                self.errorLabel.isHidden = false
                return
            }

            self.recordUndo("Auto-Fill Metadata")
            var updatedTracks = self.multiTracks
            var matchedCount = 0
            for idx in updatedTracks.indices {
                let id = updatedTracks[idx].id
                if let match = matchesByID[id] {
                    matchedCount += 1
                    Self.applyMatch(match, to: &updatedTracks[idx])
                }
                if let urls = artworkCandidatesByID[id],
                   let firstURL = urls.first,
                   let data = fetchedArtworkByPrimaryURL[firstURL] {
                    self.multiArtworkByTrackID[id] = data
                }
            }
            self.multiTracks = updatedTracks

            // Preview shared album art in header / Artwork tab when matched tracks share artwork.
            let fetchedArtworkValues = updatedTracks.compactMap { self.multiArtworkByTrackID[$0.id] }
            if let firstArt = fetchedArtworkValues.first,
               fetchedArtworkValues.count == updatedTracks.count,
               fetchedArtworkValues.dropFirst().allSatisfy({ $0 == firstArt }),
               let img = Self.decodeThumbnailImage(data: firstArt, maxPixels: 1000) {
                self.draft?.artworks = [ArtworkSlot(data: firstArt, image: img)]
                self.draft?.selectedArtworkIndex = 0
                self.draft?.artworksModified = false
                self.dirtyFields.remove(.artwork)
            } else if let firstArt = fetchedArtworkValues.first,
                      let img = Self.decodeThumbnailImage(data: firstArt, maxPixels: 1000),
                      self.draft?.artworks.isEmpty == true {
                self.draft?.artworks = [ArtworkSlot(data: firstArt, image: img)]
                self.draft?.selectedArtworkIndex = 0
            }

            self.populateMultiEditFields(tracks: self.multiTracks)
            self.updateHeader()
            self.errorLabel.textColor = .secondaryLabelColor
            self.errorLabel.stringValue = "Auto-filled \(matchedCount) of \(updatedTracks.count) tracks."
            self.errorLabel.isHidden = false
        }
    }

    private static func applyMatch(_ match: MetadataMatch, to track: inout LibraryTrack) {
        if !match.title.isEmpty { track.title = match.title }
        if let artist = match.artist, !artist.isEmpty { track.artist = artist }
        if let album = match.album, !album.isEmpty { track.album = album }
        if let albumArtist = match.albumArtist, !albumArtist.isEmpty { track.albumArtist = albumArtist }
        if let year = match.year, year > 0 { track.year = year }
        if let trackNum = match.trackNumber, trackNum > 0 { track.trackNumber = trackNum }
        if let trackCount = match.trackCount, trackCount > 0 { track.trackCount = trackCount }
        if let discNum = match.discNumber, discNum > 0 { track.discNumber = discNum }
        if let discCount = match.discCount, discCount > 0 { track.discCount = discCount }
        if let genre = match.genre, !genre.isEmpty { track.genre = genre }
    }

    @objc private func lookupMatchSelected(_ sender: NSMenuItem) {
        guard pendingLookupMatches.indices.contains(sender.tag) else { return }
        applyLookupMatch(pendingLookupMatches[sender.tag], allMatches: pendingLookupMatches)
    }

    private func applyLookupMatch(_ match: MetadataMatch, allMatches: [MetadataMatch]) {
        guard var d = draft else { return }
        recordUndo("Auto-Fill Metadata")
        Self.applyMatch(match, to: &d.track)
        draft = d
        populateAllFields()
        updateHeader()

        var artworkCandidates: [URL] = []
        if let artworkURL = match.artworkURL { artworkCandidates.append(artworkURL) }
        for alt in allMatches {
            if let altURL = alt.artworkURL,
               (alt.album?.caseInsensitiveCompare(match.album ?? "") == .orderedSame
                || alt.title.caseInsensitiveCompare(match.title) == .orderedSame) {
                artworkCandidates.append(altURL)
            }
        }
        if !artworkCandidates.isEmpty {
            let targetTrackID = d.track.id
            Task { @MainActor [weak self] in
                guard let resolved = await MetadataFinderService.shared.fetchFirstWorkingArtwork(from: artworkCandidates),
                      let image = Self.decodeThumbnailImage(data: resolved.data, maxPixels: 1000),
                      let self,
                      self.draft?.track.id == targetTrackID else { return }
                self.setPrimaryOrReplaceArtwork(data: resolved.data, image: image, actionName: "Auto-Fill Artwork")
            }
        }
    }

    private func performLyricsLookup() {
        guard !isMultiEdit, let track = draft?.track else { return }
        lyricsTask?.cancel()
        errorLabel.isHidden = true
        lookupButton.isEnabled = false

        let query = LyricsQuery(
            title: songField.stringValue,
            artist: artistField.stringValue.isEmpty ? nil : artistField.stringValue,
            album: albumField.stringValue.isEmpty ? nil : albumField.stringValue,
            durationSeconds: track.durationMs > 0 ? track.durationMs / 1000 : nil
        )

        lyricsTask = Task { @MainActor [weak self] in
            let resolver = LyricsResolver(providers: LyricsResolver.defaultChain())
            let outcome = await resolver.resolve(query: query, rejectNonCJKForCJKQuery: false)
            guard !Task.isCancelled, let self else { return }
            self.lookupButton.isEnabled = true
            self.updateLookupOptionHint(optionPressed: NSApp.currentEvent?.modifierFlags.contains(.option) == true)

            switch outcome {
            case .matched(.lyrics(let plainText, _, _)):
                self.recordUndo("Fetch Lyrics")
                self.lyricsTextView.string = plainText
                self.customLyricsCheckbox.state = .on
                self.lyricsTextView.isEditable = true
                self.draft?.track.lyrics = plainText
                self.draft?.track.customLyrics = true
                self.draft?.track.hasLyrics = LyricsText.isReal(plainText)
                self.dirtyFields.insert(.lyrics)
                self.dirtyFields.insert(.customLyrics)
                self.updateLyricsEmptyState()
            case .matched(.instrumental):
                self.recordUndo("Fetch Lyrics")
                self.errorLabel.textColor = .secondaryLabelColor
                self.errorLabel.stringValue = "Instrumental track — no lyrics tag will be written."
                self.errorLabel.isHidden = false
                PlayerActivityController.shared.notice("Instrumental track — no lyrics tag will be written.")
                self.lyricsTextView.string = ""
                self.customLyricsCheckbox.state = .off
                self.lyricsTextView.isEditable = false
                self.draft?.track.lyrics = nil
                self.draft?.track.customLyrics = false
                self.draft?.track.hasLyrics = false
                self.dirtyFields.insert(.lyrics)
                self.dirtyFields.insert(.customLyrics)
                self.updateLyricsEmptyState()
            case .notFound:
                self.errorLabel.textColor = .secondaryLabelColor
                self.errorLabel.stringValue = "No valid lyrics found."
                self.errorLabel.isHidden = false
                PlayerActivityController.shared.notice("No lyrics found.")
            }
        }
    }
}
#endif
