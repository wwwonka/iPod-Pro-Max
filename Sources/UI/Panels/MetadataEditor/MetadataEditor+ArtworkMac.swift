#if canImport(AppKitBackend)
import AppKit
import Foundation
import LibraryKit
import MediaKit
import MetadataKit
import PluginKit
import UniformTypeIdentifiers

extension MetadataEditorWindowController {
    func cachedArtworkImage(for key: String?) -> NSImage? {
        guard let key, !key.isEmpty, let artworkFolder else { return nil }
        let url = artworkFolder.appendingPathComponent("\(key).jpg")
        return ThumbnailStore.shared.cached(url, pixels: 1000)
            ?? ThumbnailStore.shared.cached(url, pixels: 600)
            ?? ThumbnailStore.shared.cached(url, pixels: 128)
    }

    private nonisolated static func resolveTrackArtworks(
        path: String,
        artworkKey: String?,
        artworkFolder: URL?
    ) async -> [(Data?, NSImage)] {
        var cachedPrimary: NSImage?
        if let artworkKey, !artworkKey.isEmpty, let artworkFolder {
            let url = artworkFolder.appendingPathComponent("\(artworkKey).jpg")
            cachedPrimary = await ThumbnailStore.shared.image(url, pixels: 1000)
        }
        let fileArtworks = await Task.detached(priority: .utility) { () -> [(Data, NSImage)] in
            guard !path.isEmpty else { return [] }
            let rawList = PortableTagReader.readArtworks(URL(fileURLWithPath: path))
            return rawList.compactMap { data -> (Data, NSImage)? in
                guard let image = Self.decodeThumbnailImage(data: data, maxPixels: 1000) else { return nil }
                return (data, image)
            }
        }.value

        if !fileArtworks.isEmpty {
            return fileArtworks.map { ($0.0, $0.1) }
        }
        if let cachedPrimary {
            return [(nil, cachedPrimary)]
        }
        return []
    }

    static func isSameCover(
        previousKey: String?,
        previousData: Data?,
        previousHadArt: Bool,
        nextKey: String?,
        nextSlots: [ArtworkSlot]
    ) -> Bool {
        let nextHadArt = !nextSlots.isEmpty
        if !previousHadArt && !nextHadArt { return true }
        if previousHadArt != nextHadArt { return false }
        if let prev = previousData, let next = nextSlots.first?.data {
            return prev == next
        }
        if let pk = previousKey, !pk.isEmpty, pk == nextKey {
            return true
        }
        return false
    }

    func scheduleArtworkPrefetch() {
        prefetchTask?.cancel()
        guard !isMultiEdit, !rows.isEmpty else { return }

        let offsets = [-1, 1, -2, 2]
        let validWindowIndices = Set(
            offsets.compactMap { offset -> Int? in
                let idx = currentIndex + offset
                return rows.indices.contains(idx) ? idx : nil
            }
        )
        let keepIDs = Set(
            rows.indices
                .filter { abs($0 - currentIndex) <= 6 }
                .compactMap { UUID(uuidString: rows[$0].id) }
        )
        prefetchedArtworks = prefetchedArtworks.filter { keepIDs.contains($0.key) }

        var targets: [(UUID, String, String?)] = []
        for offset in offsets {
            let idx = currentIndex + offset
            guard validWindowIndices.contains(idx) else { continue }
            let row = rows[idx]
            let track = UUID(uuidString: row.id).flatMap { edits?.track(id: $0) } ?? fallbackTrack(from: row)
            if prefetchedArtworks[track.id] == nil {
                targets.append((track.id, track.path, track.artworkKey))
            }
        }
        guard !targets.isEmpty else { return }

        let folder = artworkFolder
        prefetchTask = Task(priority: .utility) { [weak self] in
            for (trackID, path, key) in targets {
                if Task.isCancelled { return }
                let resolved = await Self.resolveTrackArtworks(path: path, artworkKey: key, artworkFolder: folder)
                if Task.isCancelled { return }
                await MainActor.run { [weak self] in
                    guard let self, !Task.isCancelled else { return }
                    self.prefetchedArtworks[trackID] = resolved.map { ArtworkSlot(data: $0.0, image: $0.1) }
                }
            }
        }
    }

    func loadArtworkAsyncIfNeeded(
        for track: LibraryTrack,
        previousArtworkKey: String? = nil,
        previousArtworkData: Data? = nil,
        previousHadArt: Bool = false,
        hadSyncDisplay: Bool = false,
        animateIfDifferent: Bool = false
    ) {
        let targetID = track.id
        let key = track.artworkKey
        let folder = artworkFolder
        let path = track.path
        artworkLoadTask = Task { [weak self] in
            let resolved = await Self.resolveTrackArtworks(path: path, artworkKey: key, artworkFolder: folder)
            guard !Task.isCancelled, let self, self.draft?.track.id == targetID else { return }

            let slots = resolved.map { ArtworkSlot(data: $0.0, image: $0.1) }
            self.prefetchedArtworks[targetID] = slots

            guard self.draft?.artworksModified != true else { return }
            let hadMultiChange = (self.draft?.artworks.count ?? 0) != slots.count
            self.draft?.artworks = slots
            self.draft?.selectedArtworkIndex = 0

            let sameCover = Self.isSameCover(
                previousKey: previousArtworkKey,
                previousData: previousArtworkData,
                previousHadArt: previousHadArt,
                nextKey: key,
                nextSlots: slots
            )
            let shouldFade = animateIfDifferent && !sameCover

            if !hadSyncDisplay {
                // Only animate when transitioning to a genuinely different visual (or from/to placeholder),
                // or show the final resolved state silently when stepping onto an identical cover.
                self.refreshArtworkDisplay(animated: shouldFade)
            } else if hadMultiChange {
                // Primary art was already on screen synchronously; refresh drawer thumbnails silently.
                self.refreshArtworkDisplay(animated: false)
            }
        }
    }

    nonisolated static func decodeThumbnailImage(data: Data, maxPixels: Int = 1000) -> NSImage? {
        guard !data.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixels,
                kCGImageSourceCreateThumbnailWithTransform: true,
              ] as CFDictionary) else { return nil }
        return NSImage(cgImage: cgImage, size: .zero)
    }

    func refreshArtworkDisplay(animated: Bool = false) {
        guard let draft else {
            artworkDropBox.setImage(placeholderArtworkImage(size: 260), isPlaceholder: true, animated: animated)
            headerArtworkControl.setImage(placeholderArtworkImage(size: 86), animated: animated)
            artworkTabHost.configure(artworks: [], selectedIndex: 0, isMultiEdit: isMultiEdit)
            return
        }
        let slots = draft.artworks
        if slots.isEmpty {
            artworkDropBox.setImage(placeholderArtworkImage(size: 260), isPlaceholder: true, animated: animated)
            headerArtworkControl.setImage(placeholderArtworkImage(size: 86), animated: animated)
            artworkTabHost.configure(artworks: [], selectedIndex: 0, isMultiEdit: isMultiEdit)
            return
        }
        let idx = min(max(0, draft.selectedArtworkIndex), slots.count - 1)
        artworkDropBox.setImage(slots[0].image, isPlaceholder: false, animated: animated)
        headerArtworkControl.setImage(slots[0].image, animated: animated)
        artworkTabHost.configure(artworks: slots.map(\.image), selectedIndex: idx, isMultiEdit: isMultiEdit)
    }

    func placeholderArtworkImage(size: CGFloat) -> NSImage? {
        AlbumArtwork.placeholder(for: size <= 120 ? headerArtworkView : largeArtworkView)
    }

    @objc func searchArtworkClicked() {
        guard !isMultiEdit, let track = draft?.track else { return }
        lookupTask?.cancel()
        errorLabel.isHidden = true
        searchArtworkButton.isEnabled = false

        let query = MetadataQuery(
            title: songField.stringValue,
            artist: artistField.stringValue.isEmpty ? nil : artistField.stringValue,
            album: albumField.stringValue.isEmpty ? nil : albumField.stringValue,
            durationMs: track.durationMs,
            filePath: track.path
        )

        lookupTask = Task { @MainActor [weak self] in
            let matches = await MetadataFinderService.shared.search(query: query, forceAllProviders: true)
            let urls = matches.compactMap(\.artworkURL)
            let resolved = await MetadataFinderService.shared.fetchFirstWorkingArtwork(from: urls)
            guard !Task.isCancelled, let self else { return }
            self.searchArtworkButton.isEnabled = true
            guard let resolved, let image = NSImage(data: resolved.data) else {
                self.errorLabel.textColor = .secondaryLabelColor
                self.errorLabel.stringValue = "No album artwork found online."
                self.errorLabel.isHidden = false
                return
            }
            self.setPrimaryOrReplaceArtwork(data: resolved.data, image: image)
        }
    }

    @objc func addArtworkClicked() {
        openArtworkFilePicker(replacePrimary: false)
    }

    func choosePrimaryArtworkClicked() {
        openArtworkFilePicker(replacePrimary: true)
    }

    private func openArtworkFilePicker(replacePrimary: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if #available(macOS 11, *) {
            panel.allowedContentTypes = [.image]
        } else {
            panel.allowedFileTypes = ["png", "jpg", "jpeg", "tiff", "heic", "webp"]
        }
        guard let window else { return }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor [weak self] in
                let loaded = await Task.detached(priority: .userInitiated) { () -> (Data, NSImage)? in
                    guard let data = try? Data(contentsOf: url),
                          let img = Self.decodeThumbnailImage(data: data, maxPixels: 1000) else { return nil }
                    return (data, img)
                }.value
                guard let self, let (data, image) = loaded else { return }
                if replacePrimary {
                    self.setPrimaryOrReplaceArtwork(data: data, image: image)
                } else {
                    self.addOrSetArtwork(data: data, image: image)
                }
            }
        }
    }

    func deletePrimaryArtworkFromHeader() {
        guard let d = draft, !d.artworks.isEmpty else { return }
        recordUndo("Remove Artwork")
        var copy = d
        copy.artworks.remove(at: 0)
        copy.selectedArtworkIndex = min(copy.selectedArtworkIndex, max(0, copy.artworks.count - 1))
        if copy.artworks.isEmpty {
            copy.track.artworkKey = nil
        }
        copy.artworksModified = true
        draft = copy
        dirtyFields.insert(.artwork)
        refreshArtworkDisplay()
    }

    func handleDroppedArtworkData(_ data: Data, addAsOther: Bool) {
        Task { @MainActor [weak self] in
            let decoded = await Task.detached(priority: .userInitiated) { () -> (Data, NSImage)? in
                guard let img = Self.decodeThumbnailImage(data: data, maxPixels: 1000) else { return nil }
                return (data, img)
            }.value
            guard let self, let (rawData, image) = decoded else { return }
            if addAsOther && !(self.draft?.artworks.isEmpty ?? true) && !self.isMultiEdit {
                self.addOrSetArtwork(data: rawData, image: image)
            } else if !addAsOther && !(self.draft?.artworks.isEmpty ?? true) && !self.isMultiEdit {
                self.promoteNewPrimaryDemotingExisting(data: rawData, image: image)
            } else {
                self.setPrimaryOrReplaceArtwork(data: rawData, image: image)
            }
        }
    }

    private func promoteNewPrimaryDemotingExisting(data: Data, image: NSImage) {
        guard var d = draft else { return }
        recordUndo("Change Album Artwork")
        if !d.artworks.isEmpty && d.artworks[0].data == nil,
           let key = d.track.artworkKey, !key.isEmpty, let folder = artworkFolder {
            d.artworks[0].data = try? Data(contentsOf: folder.appendingPathComponent("\(key).jpg"))
        }
        d.artworks.insert(ArtworkSlot(data: data, image: image), at: 0)
        d.selectedArtworkIndex = 0
        d.artworksModified = true
        draft = d
        dirtyFields.insert(.artwork)
        refreshArtworkDisplay()
    }

    func setPrimaryOrReplaceArtwork(data: Data, image: NSImage, actionName: String = "Set Artwork") {
        guard var d = draft else { return }
        recordUndo(actionName)
        if d.artworks.isEmpty {
            d.artworks = [ArtworkSlot(data: data, image: image)]
        } else {
            d.artworks[0] = ArtworkSlot(data: data, image: image)
        }
        d.selectedArtworkIndex = 0
        d.artworksModified = true
        draft = d
        dirtyFields.insert(.artwork)
        refreshArtworkDisplay()
    }

    private func addOrSetArtwork(data: Data, image: NSImage) {
        guard var d = draft else { return }
        recordUndo("Add Artwork")
        let slot = ArtworkSlot(data: data, image: image)
        if isMultiEdit || d.artworks.isEmpty {
            d.artworks = [slot]
            d.selectedArtworkIndex = 0
        } else {
            // Appends as "Other Artwork" when artwork already exists (just like Apple Music).
            d.artworks.append(slot)
            d.selectedArtworkIndex = d.artworks.count - 1
        }
        d.artworksModified = true
        draft = d
        dirtyFields.insert(.artwork)
        refreshArtworkDisplay()
    }

    func deleteArtworkClicked() {
        guard var d = draft, !d.artworks.isEmpty else { return }
        recordUndo("Remove Artwork")
        let removeIdx = min(max(0, d.selectedArtworkIndex), d.artworks.count - 1)
        d.artworks.remove(at: removeIdx)
        d.selectedArtworkIndex = min(removeIdx, max(0, d.artworks.count - 1))
        if d.artworks.isEmpty {
            d.track.artworkKey = nil
        }
        d.artworksModified = true
        draft = d
        dirtyFields.insert(.artwork)
        refreshArtworkDisplay()
    }
}
#endif
