#if canImport(AppKitBackend)
import AppKit
import AppLogic
import Foundation
import LibraryKit
import MediaKit
import UniformTypeIdentifiers

extension MetadataEditorWindowController {
    func buildArtworkTab() -> NSView {
        artworkTabHost.translatesAutoresizingMaskIntoConstraints = false
        artworkTabHost.onDropArtwork = { [weak self] data, isOtherZone in
            self?.handleDroppedArtworkData(data, addAsOther: isOtherZone)
        }
        artworkTabHost.onSelectArtworkIndex = { [weak self] index in
            self?.draft.selectedPicture = index
        }
        artworkTabHost.onDeleteSelected = { [weak self] in
            self?.deleteArtworkClicked()
        }
        artworkTabHost.onReturnToTabBar = { [weak self] in
            guard let self else { return }
            self.window?.makeFirstResponder(self.tabBarContainer)
        }
        artworkTabHost.onDoubleClickPrimary = { [weak self] in
            self?.choosePrimaryArtworkClicked()
        }
        return artworkTabHost
    }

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

    func scheduleArtworkPrefetch() {
        prefetchTask?.cancel()
        guard !isMultiEdit, !rows.isEmpty else { return }

        let offsets = [-1, 1, -2, 2]
        let keepIDs = Set(
            rows.indices
                .filter { abs($0 - currentIndex) <= 6 }
                .compactMap { UUID(uuidString: rows[$0].id) }
        )
        prefetchedArtworks = prefetchedArtworks.filter { keepIDs.contains($0.key) }

        var targets: [(UUID, String, String?)] = []
        for offset in offsets {
            let idx = currentIndex + offset
            guard let track = song(at: idx) else { continue }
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
                    self.prefetchedArtworks[trackID] = resolved.map { Draft.Picture(data: $0.0, image: $0.1) }
                }
            }
        }
    }

    /// Reads the pictures in the song's file. `isShown`: its cover is already on screen, only its other
    /// pictures may be missing; otherwise it fades in when it isn't the same as the `previous` one.
    func loadArtwork(for track: LibraryTrack, comparedTo previous: Draft? = nil, isShown: Bool = false, animated: Bool = false) {
        let folder = artworkFolder
        artworkLoadTask = Task { [weak self] in
            let resolved = await Self.resolveTrackArtworks(path: track.path, artworkKey: track.artworkKey, artworkFolder: folder)
            guard !Task.isCancelled, let self, self.draft.songs.first?.id == track.id else { return }
            let pictures = resolved.map { Draft.Picture(data: $0.0, image: $0.1) }
            self.prefetchedArtworks[track.id] = pictures
            guard !self.draft.picturesChanged else { return }
            let countChanged = self.draft.pictures.count != pictures.count
            self.draft.show(pictures)
            if !isShown {
                let isNew = previous.map { !self.draft.hasSameCover(as: $0) } ?? false
                self.refreshArtworkDisplay(animated: animated && isNew)
            } else if countChanged {
                self.refreshArtworkDisplay()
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
        let pictures = draft.pictures.map(\.image)
        artworkDropBox.setImage(pictures.first ?? placeholderArtworkImage(size: 260), isPlaceholder: pictures.isEmpty, animated: animated)
        headerArtworkControl.setImage(pictures.first ?? placeholderArtworkImage(size: 86), animated: animated)
        artworkTabHost.configure(artworks: pictures, selectedIndex: draft.selectedPicture, isMultiEdit: isMultiEdit)
    }

    /// A cover kept in the library's folder.
    func storedCover(_ key: String) -> Data? {
        artworkFolder.flatMap { try? Data(contentsOf: $0.appendingPathComponent("\(key).jpg")) }
    }

    func editPictures(_ actionName: String, _ change: (inout Draft) -> Void) {
        edit(actionName, change)
        refreshArtworkDisplay()
    }

    func placeholderArtworkImage(size: CGFloat) -> NSImage? {
        AlbumArtwork.placeholder(for: size <= 120 ? headerArtworkView : largeArtworkView)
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
                self.editPictures(replacePrimary ? "Set Artwork" : "Add Artwork") { draft in
                    let picture = Draft.Picture(data: data, image: image)
                    if replacePrimary { draft.replaceCover(picture) } else { draft.add(picture) }
                }
            }
        }
    }

    func handleDroppedArtworkData(_ data: Data, addAsOther: Bool) {
        Task { @MainActor [weak self] in
            let decoded = await Task.detached(priority: .userInitiated) { Self.decodeThumbnailImage(data: data) }.value
            guard let self, let decoded else { return }
            let picture = Draft.Picture(data: data, image: decoded)
            self.editPictures(addAsOther ? "Add Artwork" : "Change Album Artwork") { draft in
                if addAsOther { draft.add(picture) } else { draft.insertCover(picture, stored: self.storedCover) }
            }
        }
    }

    func deletePrimaryArtworkFromHeader() {
        editPictures("Remove Artwork") { $0.removeCover() }
    }

    func deleteArtworkClicked() {
        editPictures("Remove Artwork") { $0.removeSelectedPicture() }
    }
}
#endif
