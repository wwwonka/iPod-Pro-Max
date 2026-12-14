import AppLogic
import Foundation
import iPodKit
import LibraryKit
import MediaKit
import MetadataKit
import SwiftCrossUI
#if canImport(AppKitBackend)
    import AppKit
#endif

extension ContentView {
#if canImport(AppKitBackend)
    private func lookupLibraryTrack(id: UUID) -> LibraryTrack? {
        if let track = portableLibrary?.cache.tracks.first(where: { $0.id == id }) {
            return track
        }
        let targetID = id.uuidString
        guard let currentLibrary = library,
              let row = currentLibrary.allRows.first(where: { $0.id == targetID })
        else { return nil }
        let stored = currentLibrary.tracks.first { $0.id == targetID }
        let albumInfo = currentLibrary.albums.first { album in
            album.rows.contains { $0.id == targetID }
        }
        let parsedYear = Int(row.year) ?? Int(albumInfo?.year ?? "") ?? 0
        return LibraryTrack(
            id: id,
            path: row.path ?? stored?.path ?? "",
            title: row.title,
            artist: stored?.artist ?? (row.artist.isEmpty ? nil : row.artist),
            album: stored?.album ?? (row.album.isEmpty ? nil : row.album),
            albumArtist: stored?.albumArtist ?? albumInfo?.artist,
            genre: stored?.genre ?? albumInfo?.genre,
            year: stored?.year ?? parsedYear,
            trackNumber: stored?.trackNumber ?? Int(row.number) ?? 0,
            discNumber: stored?.discNumber ?? 0,
            durationMs: stored?.durationMs ?? 0,
            fileExtension: URL(fileURLWithPath: row.path ?? "").pathExtension,
            hasLyrics: row.hasLyrics,
            isFavorite: row.isFavorite,
            dateAdded: row.dateAdded ?? Date(),
            artworkKey: row.artworkKey,
            lyrics: row.lyrics
        )
    }

    private func availableMetadataGenres() -> [String] {
        if let tracks = portableLibrary?.cache.tracks {
            let genres = tracks.compactMap { $0.genre?.trimmingCharacters(in: .whitespacesAndNewlines) }
            return Array(Set(genres.filter { !$0.isEmpty })).sorted()
        }
        let genres = library?.tracks.compactMap { $0.genre?.trimmingCharacters(in: .whitespacesAndNewlines) } ?? []
        return Array(Set(genres.filter { !$0.isEmpty })).sorted()
    }

    private func availableMetadataSuggestions() -> LibraryAutocompleteValues {
        func uniqueSorted<T>(_ items: [T], _ extract: (T) -> String?) -> [String] {
            var seen = Set<String>()
            var result: [String] = []
            for item in items {
                guard let raw = extract(item)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !raw.isEmpty else { continue }
                let key = raw.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                if seen.insert(key).inserted {
                    result.append(raw)
                }
            }
            return result.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        }
        if let tracks = portableLibrary?.cache.tracks {
            return LibraryAutocompleteValues(
                titles: uniqueSorted(tracks) { $0.title },
                artists: uniqueSorted(tracks) { $0.artist },
                albums: uniqueSorted(tracks) { $0.album },
                albumArtists: uniqueSorted(tracks) { $0.albumArtist },
                composers: uniqueSorted(tracks) { $0.composer },
                groupings: uniqueSorted(tracks) { $0.grouping },
                genres: uniqueSorted(tracks) { $0.genre }
            )
        }
        let rows = library?.allRows ?? []
        return LibraryAutocompleteValues(
            titles: uniqueSorted(rows) { $0.title },
            artists: uniqueSorted(rows) { $0.artist },
            albums: uniqueSorted(rows) { $0.album },
            albumArtists: [],
            composers: [],
            groupings: [],
            genres: []
        )
    }

    private func currentCommandRows() -> [TrackRow] {
        let active = TrackInfoCommand.currentSelection()
        if !active.isEmpty { return active }
        guard !selectedSongIDs.isEmpty, let rows = library?.allRows else { return [] }
        let ids = Set(selectedSongIDs)
        return rows.filter { ids.contains($0.id) }
    }

    func configureMetadataEditor() {
        MetadataEditorController.shared.configure(
            artworkFolder: portableLibrary?.store.artwork ?? library?.artworkFolder,
            trackLookup: { [self] id in lookupLibraryTrack(id: id) },
            genreProvider: { [self] in availableMetadataGenres() },
            suggestionsProvider: { [self] in availableMetadataSuggestions() },
            onSaveTracks: { [self] updatedTracks, customArtworkData, additionalArtworkData, perTrackArtworkData, completion in
                saveTracksMetadata(
                    updatedTracks,
                    customArtworkData: customArtworkData,
                    additionalArtworkData: additionalArtworkData,
                    perTrackArtworkData: perTrackArtworkData,
                    completion: completion
                )
            }
        )
        BatchLookupCommand.onLookup = { [self] rows in
            runBatchLookup(for: rows)
        }
        AppCommands.fetchTrackMetadata = { [self] in
            let targets = currentCommandRows()
            if !targets.isEmpty { runBatchLookup(for: targets) }
        }
        AppCommands.isSelectionFavorited = { [self] in
            let targets = currentCommandRows()
            return !targets.isEmpty && targets.allSatisfy { ListAppearance.shared.isFavorite($0) }
        }
        AppCommands.toggleTrackFavorite = { [self] in
            let targets = currentCommandRows()
            guard !targets.isEmpty else { return }
            let nextFav = targets.contains { !ListAppearance.shared.isFavorite($0) }
            setFavorite(nextFav, ids: targets.map(\.id))
        }
        AppCommands.canEnqueueSelected = { [self] in
            currentCommandRows().contains { $0.path != nil }
        }
        AppCommands.enqueueSelectedNext = { [self] in
            let targets = currentCommandRows().filter { $0.path != nil }
            guard !targets.isEmpty else { return }
            PlaybackController.shared.artworkFolder = library?.artworkFolder
            PlaybackController.shared.enqueue(targets, next: true)
        }
        AppCommands.enqueueSelectedLast = { [self] in
            let targets = currentCommandRows().filter { $0.path != nil }
            guard !targets.isEmpty else { return }
            PlaybackController.shared.artworkFolder = library?.artworkFolder
            PlaybackController.shared.enqueue(targets, next: false)
        }
        AppCommands.canRevealSelectedTracks = { [self] in
            currentCommandRows().contains { $0.path != nil }
        }
        AppCommands.revealSelectedTracks = { [self] in
            let urls = currentCommandRows().compactMap { $0.path.map { URL(fileURLWithPath: $0) } }
            if !urls.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(urls) }
        }
        SettingsController.shared.onSetKeepMusicFoldersOrganized = { [self] enabled in
            setKeepMusicFoldersOrganized(enabled)
        }
        SettingsController.shared.onUndoOrganization = { [self] in
            undoLastOrganizationBatch()
        }
    }

    private func persistKeepMusicFoldersOrganized(_ enabled: Bool, store: PortableLibraryStore) async {
        await Task.detached(priority: .utility) {
            guard var registry = try? store.data.readChecked(KnownHosts.self, from: "known_hosts.json"),
                  let idx = registry.hosts.firstIndex(where: { $0.id == store.hostID }) else { return }
            registry.hosts[idx].keepMusicFoldersOrganized = enabled
            try? store.data.write(registry, to: "known_hosts.json")
        }.value
        let hasLog = !LibraryOrganizer.loadMoveLog(hostFolder: store.hostFolder.url).entries.isEmpty
        SettingsController.shared.updateOrganizationState(enabled: enabled, canUndo: hasLog)
    }

    private func setKeepMusicFoldersOrganized(_ enabled: Bool) {
        guard let loaded = portableLibrary else { return }
        if !enabled {
            Task { @MainActor [self] in
                await persistKeepMusicFoldersOrganized(false, store: loaded.store)
                PlayerActivityController.shared.notice("Folder organization turned off.")
            }
            return
        }
        let org = currentOrganizerConfig()
        guard !org.roots.isEmpty else { return }
        let tracks = loaded.cache.tracks
        Task { @MainActor [self] in
            let moves = await Task.detached(priority: .utility) {
                LibraryOrganizer.planMoves(for: tracks, musicRoots: org.roots)
            }.value
            if moves.isEmpty {
                await persistKeepMusicFoldersOrganized(true, store: loaded.store)
                PlayerActivityController.shared.notice("Music folders are already organized.")
                return
            }
            OrganizePreviewController.shared.show(moves: moves) { [self] choice in
                Task { @MainActor [self] in
                    switch choice {
                    case .cancel:
                        let hasLog = !LibraryOrganizer.loadMoveLog(hostFolder: loaded.store.hostFolder.url).entries.isEmpty
                        SettingsController.shared.updateOrganizationState(enabled: false, canUndo: hasLog)
                    case .enableOnly:
                        await persistKeepMusicFoldersOrganized(true, store: loaded.store)
                        PlayerActivityController.shared.notice("Folder organization enabled.")
                    case .enableAndMove:
                        await persistKeepMusicFoldersOrganized(true, store: loaded.store)
                        let activityID = "organize-folders-\(UUID().uuidString)"
                        PlayerActivityController.shared.begin(activityID, kind: .importing, title: "Organizing Music Folders")
                        let hostFolder = loaded.store.hostFolder.url
                        let moveResult = await Task.detached(priority: .utility) {
                            LibraryOrganizer.applyMoves(moves, hostFolder: hostFolder)
                        }.value
                        if !moveResult.movedTrackPaths.isEmpty {
                            session.write("organize-enable") { cache, _ in
                                for idx in cache.tracks.indices {
                                    if let newPath = moveResult.movedTrackPaths[cache.tracks[idx].id] {
                                        cache.tracks[idx].path = newPath
                                    }
                                }
                            }
                        }
                        let hasLog = !LibraryOrganizer.loadMoveLog(hostFolder: hostFolder).entries.isEmpty
                        SettingsController.shared.updateOrganizationState(enabled: true, canUndo: hasLog)
                        PlayerActivityController.shared.progress(
                            activityID,
                            detail: "Moved \(moveResult.movedCount) file\(moveResult.movedCount == 1 ? "" : "s")",
                            fraction: 1
                        )
                        PlayerActivityController.shared.finish(
                            activityID,
                            error: moveResult.failed.isEmpty ? nil : moveResult.failed.joined(separator: " · ")
                        )
                    }
                }
            }
        }
    }

    private func undoLastOrganizationBatch() {
        guard let loaded = portableLibrary else { return }
        let org = currentOrganizerConfig()
        let hostFolder = loaded.store.hostFolder.url
        let alert = NSAlert()
        alert.messageText = "Undo the last folder organization moves?"
        alert.informativeText = "Files moved in the most recent batch will be returned to their previous paths."
        alert.addButton(withTitle: "Undo Moves")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        Task { @MainActor [self] in
            let res = await Task.detached(priority: .utility) {
                LibraryOrganizer.undoLastBatch(hostFolder: hostFolder, musicRoots: org.roots)
            }.value
            if !res.restored.isEmpty {
                session.write("organize-undo") { cache, _ in
                    for idx in cache.tracks.indices {
                        if let oldPath = res.restored[cache.tracks[idx].path] {
                            cache.tracks[idx].path = oldPath
                        }
                    }
                }
            }
            let hasLog = !LibraryOrganizer.loadMoveLog(hostFolder: hostFolder).entries.isEmpty
            SettingsController.shared.updateOrganizationState(enabled: org.enabled, canUndo: hasLog)
            if res.failed.isEmpty {
                PlayerActivityController.shared.notice("Restored \(res.restored.count) file\(res.restored.count == 1 ? "" : "s").")
            } else {
                PlayerActivityController.shared.notice("Undo incomplete: " + res.failed.joined(separator: "; "))
            }
        }
    }

    private func currentOrganizerConfig() -> (enabled: Bool, roots: [URL], hostFolder: URL?) {
        guard let loaded = portableLibrary else { return (false, [], nil) }
        let hosts = loaded.store.data.read(KnownHosts.self, from: "known_hosts.json")?.hosts ?? []
        let host = hosts.first(where: { $0.id == loaded.store.hostID })
        let enabled = host?.isMusicFolderOrganized ?? false
        let roots = (host?.sources ?? []).filter { $0.kind == .music }.map { URL(fileURLWithPath: $0.path) }
        return (enabled, roots, loaded.store.hostFolder.url)
    }

    private func runBatchLookup(for rows: [TrackRow]) {
        guard let loaded = portableLibrary else {
            PlayerActivityController.shared.notice("Open a music library before looking up metadata.")
            return
        }
        let selectedIDs = Set(rows.compactMap { UUID(uuidString: $0.id) })
        let tracks = loaded.cache.tracks.filter { selectedIDs.contains($0.id) }
        guard !tracks.isEmpty else { return }

        let activityID = "batch-meta-" + UUID().uuidString
        let resolver = LyricsResolver(providers: LyricsResolver.defaultChain(externalProviders: PluginController.shared.activeLyricsProviders()))
        let hostFolder = loaded.store.hostFolder.url

        var task: Task<Void, Never>?
        PlayerActivityController.shared.begin(activityID, kind: .sync, title: "Auto-Filling Metadata", immediate: true) {
            task?.cancel()
        }
        PlayerActivityController.shared.progress(
            activityID,
            detail: "Checking \(tracks.count) track\(tracks.count == 1 ? "" : "s")…",
            fraction: 0
        )
        task = Task { @MainActor [self] in
            let proposals = await BatchMetadataCoordinator.fetchProposals(
                for: tracks,
                lyricsResolver: resolver,
                hostFolder: hostFolder
            ) { progress in
                Task { @MainActor in
                    let scaled = progress.fraction.map { $0 * 0.60 }
                    PlayerActivityController.shared.progress(activityID, detail: progress.detail, fraction: scaled)
                }
            }
            if Task.isCancelled {
                PlayerActivityController.shared.finish(activityID, cancelled: true)
                return
            }
            let anyActionable = proposals.contains { $0.trackProposals.contains(where: \.hasAnyPendingWork) }
            if !anyActionable {
                PlayerActivityController.shared.progress(activityID, detail: "No new metadata or album art found.", fraction: 1)
                PlayerActivityController.shared.finish(activityID)
                return
            }
            await applyBatchProposals(proposals, activityID: activityID)
        }
    }

    private func applyBatchProposals(_ proposals: [BatchMetadataCoordinator.AlbumProposal], activityID: String) async {
        guard let loaded = portableLibrary else {
            PlayerActivityController.shared.finish(activityID)
            return
        }
        let org = currentOrganizerConfig()
        PlayerActivityController.shared.progress(activityID, title: "Applying Metadata & Art", detail: "Writing tags & covers…", fraction: 0.62)
        let applyResult = await BatchMetadataCoordinator.apply(
            proposals: proposals,
            store: loaded.store,
            musicRoots: org.roots,
            organizeFolders: org.enabled
        ) { progress in
            Task { @MainActor in
                let scaled = progress.fraction.map { 0.62 + $0 * 0.38 }
                PlayerActivityController.shared.progress(activityID, detail: progress.detail, fraction: scaled)
            }
        }
        if Task.isCancelled {
            PlayerActivityController.shared.finish(activityID, cancelled: true)
            return
        }
        if !applyResult.updatedTracks.isEmpty {
            let updatedIDs = Set(applyResult.updatedTracks.map { $0.id.uuidString })
            let byID = Dictionary(uniqueKeysWithValues: applyResult.updatedTracks.map { ($0.id, $0) })
            session.write("batch-metadata", completion: { [self] _ in
                if let updatedRows = self.library?.allRows.filter({ updatedIDs.contains($0.id) }) {
                    PlaybackController.shared.refreshMetadata(updatedRows)
                }
                if !applyResult.plannedMoves.isEmpty {
                    confirmAndApplyMoves(applyResult.plannedMoves)
                }
            }) { cache, _ in
                for idx in cache.tracks.indices {
                    if let u = byID[cache.tracks[idx].id] {
                        cache.tracks[idx] = u
                    }
                }
            }
        }
        let errorText = applyResult.failed.isEmpty ? nil : applyResult.failed.joined(separator: " · ")
        if errorText == nil {
            let count = applyResult.updatedTracks.count
            let detail = "\(count) track\(count == 1 ? "" : "s") updated · \(applyResult.lyricsUpdated) lyrics"
            PlayerActivityController.shared.progress(activityID, detail: detail, fraction: 1)
        }
        PlayerActivityController.shared.finish(activityID, error: errorText)
    }

    private func confirmAndApplyMoves(_ moves: [LibraryOrganizer.PlannedMove]) {
        guard !moves.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = "Move \(moves.count) file\(moves.count == 1 ? "" : "s") to match updated tags?"
        let sample = moves.prefix(5).map { "• \($0.fromURL.lastPathComponent) → \($0.toURL.deletingLastPathComponent().lastPathComponent)/\($0.toURL.lastPathComponent)" }.joined(separator: "\n")
        let more = moves.count > 5 ? "\n…and \(moves.count - 5) more" : ""
        alert.informativeText = sample + more
        alert.addButton(withTitle: "Move Files")
        alert.addButton(withTitle: "Keep Current Locations")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let hostFolder = portableLibrary?.store.hostFolder.url
        Task { @MainActor [self] in
            let moveResult = await Task.detached(priority: .utility) {
                LibraryOrganizer.applyMoves(moves, hostFolder: hostFolder)
            }.value
            guard !moveResult.movedTrackPaths.isEmpty else {
                if !moveResult.failed.isEmpty {
                    PlayerActivityController.shared.notice("Move failed: " + moveResult.failed.joined(separator: "; "))
                }
                return
            }
            session.write("organize-moves", completion: { _ in
                PlayerActivityController.shared.notice("Moved \(moveResult.movedCount) file\(moveResult.movedCount == 1 ? "" : "s").")
            }) { cache, _ in
                for idx in cache.tracks.indices {
                    if let newPath = moveResult.movedTrackPaths[cache.tracks[idx].id] {
                        cache.tracks[idx].path = newPath
                    }
                }
            }
        }
    }

    /// Asks for a picture file and makes it this artist's photo.
    func chooseArtistPhoto(_ name: String) {
        Task {
            guard let file = await chooseFile(title: "Choose a Photo of \(name)", defaultButtonLabel: "Use Photo",
                allowSelectingFiles: true, allowSelectingDirectories: false) else { return }
            if !(await ArtistPhotoController.shared.setCustomPhoto(file, for: name)) {
                transferStatus = "That picture couldn't be used."
            }
        }
    }

    private func saveTracksMetadata(
        _ updatedTracks: [LibraryTrack],
        customArtworkData: Data?,
        additionalArtworkData: [Data]? = nil,
        perTrackArtworkData: [UUID: Data]? = nil,
        completion: @escaping @MainActor (Result<Void, Error>) -> Void
    ) {
        Task { @MainActor [self] in
            do {
                // Write audio file tags + artwork off the main thread via MediaKit.TagWriter.
                let persistedTracks = try await Task.detached(priority: .utility) { () -> [LibraryTrack] in
                    var result = updatedTracks
                    for index in result.indices where result[index].source == .file && FileManager.default.fileExists(atPath: result[index].path) {
                        do {
                            let trackArtData = customArtworkData ?? perTrackArtworkData?[result[index].id]
                            try await TagWriter.writeTags(
                                for: result[index],
                                customArtworkData: trackArtData,
                                additionalArtworkData: additionalArtworkData
                            )
                            let fileURL = URL(fileURLWithPath: result[index].path)
                            result[index].fileFingerprint = try? FileFingerprint.read(fileURL)
                            if result[index].audioFingerprint == nil {
                                result[index].audioFingerprint = try? AudioFingerprint.read(fileURL)
                            }
                            if let attrs = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) {
                                if let size = attrs.fileSize { result[index].fileSize = Int64(size) }
                                if let modified = attrs.contentModificationDate { result[index].dateModified = modified }
                            }
                        } catch let error as IPodDBError {
                            if case .unsupported = error {
                                log("[metadata] skipping audio file tag write for \(URL(fileURLWithPath: result[index].path).lastPathComponent): ffmpeg unavailable")
                                continue
                            }
                            throw error
                        }
                    }
                    return result
                }.value

                let editedIDs = Set(persistedTracks.map { $0.id.uuidString })
                let org = currentOrganizerConfig()
                let plannedMoves = org.enabled ? LibraryOrganizer.planMoves(for: persistedTracks, musicRoots: org.roots) : []
                if portableLibrary != nil {
                    session.write("metadata", completion: { result in
                        if case .success = result, let updatedRows = self.library?.allRows.filter({ editedIDs.contains($0.id) }) {
                            PlaybackController.shared.refreshMetadata(updatedRows)
                        }
                        if case .success = result, !plannedMoves.isEmpty {
                            self.confirmAndApplyMoves(plannedMoves)
                        }
                        completion(result)
                    }) { cache, artworkFolder in
                        let clearedArtwork = customArtworkData?.isEmpty == true
                        let savedArtworkKey = clearedArtwork ? nil : customArtworkData.flatMap {
                            MetadataArtworkSaver.saveCustomArtwork($0, into: artworkFolder)
                        }
                        var savedPerTrackKeys: [UUID: String] = [:]
                        if !clearedArtwork, let perTrackArtworkData {
                            var keyByData: [Data: String] = [:]
                            for (id, data) in perTrackArtworkData where !data.isEmpty {
                                if let existing = keyByData[data] {
                                    savedPerTrackKeys[id] = existing
                                } else if let key = MetadataArtworkSaver.saveCustomArtwork(data, into: artworkFolder) {
                                    keyByData[data] = key
                                    savedPerTrackKeys[id] = key
                                }
                            }
                        }
                        let byID = Dictionary(uniqueKeysWithValues: persistedTracks.map { ($0.id, $0) })
                        for idx in cache.tracks.indices {
                            if var updated = byID[cache.tracks[idx].id] {
                                if clearedArtwork {
                                    updated.artworkKey = nil
                                } else if let savedArtworkKey {
                                    updated.artworkKey = savedArtworkKey
                                } else if let perTrackKey = savedPerTrackKeys[updated.id] {
                                    updated.artworkKey = perTrackKey
                                }
                                cache.tracks[idx] = updated
                            }
                        }
                    }
                } else {
                    let artworkFolder = library?.artworkFolder
                    let clearedArtwork = customArtworkData?.isEmpty == true
                    let (savedArtworkKey, savedPerTrackKeys) = await Task.detached(priority: .utility) { () -> (String?, [UUID: String]) in
                        guard !clearedArtwork, let artworkFolder else { return (nil, [:]) }
                        let primaryKey = customArtworkData.flatMap { MetadataArtworkSaver.saveCustomArtwork($0, into: artworkFolder) }
                        var perTrack: [UUID: String] = [:]
                        if let perTrackArtworkData {
                            var keyByData: [Data: String] = [:]
                            for (id, data) in perTrackArtworkData where !data.isEmpty {
                                if let existing = keyByData[data] {
                                    perTrack[id] = existing
                                } else if let key = MetadataArtworkSaver.saveCustomArtwork(data, into: artworkFolder) {
                                    keyByData[data] = key
                                    perTrack[id] = key
                                }
                            }
                        }
                        return (primaryKey, perTrack)
                    }.value
                    let adjustedTracks = persistedTracks.map { track -> LibraryTrack in
                        var copy = track
                        if let key = savedPerTrackKeys[copy.id] {
                            copy.artworkKey = key
                        }
                        return copy
                    }
                    session.updateInMemory { $0.updatingMetadata(adjustedTracks, savedArtworkKey: savedArtworkKey) }
                    if let updatedRows = library?.allRows.filter({ editedIDs.contains($0.id) }) {
                        PlaybackController.shared.refreshMetadata(updatedRows)
                    }
                    completion(.success(()))
                }
            } catch {
                completion(.failure(error))
            }
        }
    }
#endif
}
