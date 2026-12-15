import Foundation
import LibraryKit
import PluginKit

/// Shares download slots across subscriptions and runs missing tracks before quality upgrades.
actor SubscriptionDownloadScheduler {
    private let host: any SubscriptionPluginHost
    private let slots: DownloadSlots

    init(host: any SubscriptionPluginHost, simultaneousDownloads: Int) {
        self.host = host
        slots = DownloadSlots(simultaneousDownloads)
    }

    func setLimit(_ count: Int) async { await slots.setLimit(count) }

    private struct Run: Sendable {
        let qualityPolicy: QualityPolicy
        let serviceName: String
        let downloadFolder: URL
        let partRootDir: URL
        let artworkDir: URL
        let artworkCache: AlbumArtworkCache
        let stateBox: SubscriptionDownloadState
        let pace: ProgressPace
        let onTrackReady: @Sendable ([SubscribedTrackEntry], LibraryTrack, UUID?) async -> Void
        let onCheckpoint: @Sendable ([SubscribedTrackEntry], [LibraryTrack]) async -> Void
    }

    func run(
        plan: SubscriptionPlan,
        resolvers: SubscriptionResolvers,
        downloads: SubscriptionDownloads,
        qualityPolicy: QualityPolicy,
        serviceName: String,
        downloadFolder: URL,
        artworkDir: URL,
        artworkCache: AlbumArtworkCache,
        onTrackReady: @escaping @Sendable ([SubscribedTrackEntry], LibraryTrack, UUID?) async -> Void,
        onCheckpoint: @escaping @Sendable ([SubscribedTrackEntry], [LibraryTrack]) async -> Void,
        onProgress: @escaping @Sendable (SubscriptionDownloadState.Snapshot) async -> Void
    ) async -> SubscriptionDownloadState.Snapshot {
        let state = SubscriptionDownloadState(
            items: plan.items, liveStates: plan.liveStates,
            totalToDownload: plan.downloadKeys.count + plan.upgrades.count
        )
        let sendProgress: @Sendable () async -> Void = { await onProgress(state.snapshot()) }
        let pace = ProgressPace(send: sendProgress)
        await sendProgress()

        let partRootDir = downloadFolder.appendingPathComponent(".ippm-parts-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: partRootDir, withIntermediateDirectories: true)
        let run = Run(qualityPolicy: qualityPolicy, serviceName: serviceName, downloadFolder: downloadFolder,
                      partRootDir: partRootDir, artworkDir: artworkDir, artworkCache: artworkCache,
                      stateBox: state, pace: pace, onTrackReady: onTrackReady, onCheckpoint: onCheckpoint)

        await downloadMissing(plan: plan, resolvers: resolvers, downloads: downloads, run: run)
        if !plan.upgrades.isEmpty && !Task.isCancelled && !downloads.isStopped && !state.isDiskFullPaused {
            await upgrade(plan: plan, resolvers: resolvers, downloads: downloads, run: run)
        }

        await pace.finish()
        state.settle()
        let final = state.snapshot()
        try? FileManager.default.removeItem(at: partRootDir)
        return final
    }

    private func downloadMissing(
        plan: SubscriptionPlan, resolvers: SubscriptionResolvers, downloads: SubscriptionDownloads, run: Run
    ) async {
        let songs = plan.items
        let indexByKey = Dictionary(songs.enumerated().map { ($1.key, $0) }, uniquingKeysWith: { first, _ in first })
        await withTaskGroup(of: Void.self) { group in
            for await request in downloads.open(plan.downloadKeys) {
                let place = await slots.reserve(urgent: request.isUrgent)
                group.addTask(priority: .utility) {
                    await downloads.run(request.key) {
                        guard let idx = indexByKey[request.key], songs[idx].libraryTrackID == nil else { return }
                        let itemResolvers = resolvers.forTrack(songs[idx].trackRef)
                        guard !itemResolvers.isEmpty else { return }
                        run.stateBox.begin(index: idx)
                        run.pace.changed()
                        if (try? await self.slots.turn(of: place)) != nil {
                            await self.processTrack(index: idx, item: songs[idx], resolverIDs: itemResolvers, run: run)
                        }
                        run.stateBox.end(index: idx, wasStopped: downloads.isStopped(request.key))
                        run.pace.changed()
                    }
                    await self.slots.giveBack(place)
                }
            }
        }
    }

    private func upgrade(
        plan: SubscriptionPlan, resolvers: SubscriptionResolvers, downloads: SubscriptionDownloads, run: Run
    ) async {
        for target in plan.upgrades {
            run.stateBox.setState(for: plan.items[target.index].key, state: .waiting)
        }
        run.pace.changed()

        await withTaskGroup(of: Void.self) { group in
            for target in plan.upgrades {
                if Task.isCancelled || downloads.isStopped || run.stateBox.isDiskFullPaused { break }
                let place = await slots.reserve(urgent: false)
                group.addTask(priority: .utility) {
                    defer { Task { await self.slots.giveBack(place) } }
                    guard (try? await self.slots.turn(of: place)) != nil, !downloads.isStopped else { return }
                    await self.processUpgradeTrack(index: target.index, item: plan.items[target.index],
                                                   localTrack: target.localTrack, resolverIDs: resolvers.forUpgrades, run: run)
                }
            }
        }
    }

    private func publishDownload(_ track: LibraryTrack, replacing trackID: UUID?, run: Run) async {
        let (items, added) = run.stateBox.checkpointData()
        run.pace.changed()
        await run.onTrackReady(items, track, trackID)
        await run.onCheckpoint(items, added)
    }

    private enum AttemptOutcome {
        case downloaded(track: LibraryTrack, isYouTube: Bool)
        case unsuccessful(anyCandidatesFound: Bool, reason: String?)
    }

    private func attemptDownload(
        item: SubscribedTrackEntry,
        resolverIDs: [String],
        run: Run,
        candidateFilter: (Candidate) -> Bool
    ) async -> AttemptOutcome {
        var lastReason: String?
        var anyCandidatesFound = false
        let preferYouTubeVideo = TrackTextNormalizer.hasVideoVersionQualifier(
            title: item.trackRef.title,
            album: item.trackRef.album
        ) && resolverIDs.contains("yt-dlp")
        let orderedForTrack = preferYouTubeVideo
            ? ["yt-dlp"] + resolverIDs.filter { $0 != "yt-dlp" }
            : resolverIDs

        for resolverID in orderedForTrack {
            if Task.isCancelled || run.stateBox.isDiskFullPaused { break }
            if resolverID == "yt-dlp" && run.stateBox.isYTDLPRateLimited { continue }

            run.stateBox.setState(for: item.key, state: .searching(resolver: resolverID))
            run.pace.changed()

            let searchResults: [Candidate]
            do {
                searchResults = try await host.searchCandidates(
                    resolverID: resolverID,
                    track: item.trackRef,
                    policy: run.qualityPolicy,
                    onPartial: { _ in }
                )
            } catch let pErr as PluginError {
                if pErr.code == .rateLimited && resolverID == "yt-dlp" {
                    run.stateBox.markYTDLPRateLimited()
                }
                lastReason = pErr.message
                continue
            } catch {
                lastReason = error.localizedDescription
                continue
            }

            let ranked = CandidateScorer.rank(
                candidates: searchResults,
                for: item.trackRef,
                policy: run.qualityPolicy,
                resolverOrder: resolverIDs
            ).filter(candidateFilter)

            if !ranked.isEmpty {
                anyCandidatesFound = true
            }

            // Try top 3 candidates from this resolver before falling back to next resolver (`SUB-12`).
            for candidate in ranked.prefix(3) {
                if Task.isCancelled || run.stateBox.isDiskFullPaused { break }
                if resolverID == "yt-dlp" && run.stateBox.isYTDLPRateLimited { break }

                run.stateBox.setState(for: item.key, state: .downloading(resolver: resolverID, progress: 0))
                run.pace.changed()

                let isYT = (resolverID == "yt-dlp")
                let trackTempDir = run.partRootDir.appendingPathComponent(UUID().uuidString, isDirectory: true)
                try? FileManager.default.createDirectory(at: trackTempDir, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: trackTempDir) }

                do {
                    let downloadedFileURL = try await host.downloadCandidate(
                        resolverID: resolverID,
                        candidate: candidate,
                        destinationDir: trackTempDir,
                        onProgress: { fraction in
                            run.stateBox.setProgress(fraction, of: item.key)
                            run.pace.changed()
                        }
                    )
                    try Task.checkCancellation()

                    // Ensure downloaded file lives as `.part` before verify+finalize.
                    let sourceFile = downloadedFileURL
                    let partFile = sourceFile.pathExtension.lowercased() == "part"
                        ? sourceFile
                        : sourceFile.appendingPathExtension("part")
                    if sourceFile != partFile && FileManager.default.fileExists(atPath: sourceFile.path) {
                        try? FileManager.default.moveItem(at: sourceFile, to: partFile)
                    }

                    // The file says what was received. The search only says what the service has: yt-dlp
                    // finds WebM and delivers M4A, which can't be read under the wrong extension.
                    let receivedExt = partFile.deletingPathExtension().pathExtension
                    let suggestedExt = receivedExt.isEmpty ? candidate.container : receivedExt

                    let newTrack = try await DownloadPlacement.finalizeTrack(
                        partURL: partFile,
                        suggestedExtension: suggestedExt,
                        ref: item.trackRef,
                        serviceName: run.serviceName,
                        downloadFolder: run.downloadFolder,
                        artworkDir: run.artworkDir,
                        artworkCache: run.artworkCache,
                        isYouTube: isYT
                    )
                    return .downloaded(track: newTrack, isYouTube: isYT)
                } catch let pErr as PluginError {
                    if pErr.code == .rateLimited && isYT {
                        run.stateBox.markYTDLPRateLimited()
                    }
                    lastReason = pErr.message
                } catch let placeErr as DownloadPlacement.PlacementError where placeErr.isDiskFull {
                    run.stateBox.markDiskFull(placeErr.localizedDescription)
                    lastReason = placeErr.localizedDescription
                    break
                } catch {
                    if DownloadPlacement.isOutOfSpaceError(error) {
                        run.stateBox.markDiskFull(error.localizedDescription)
                    }
                    lastReason = error.localizedDescription
                }
            }
        }

        return .unsuccessful(anyCandidatesFound: anyCandidatesFound, reason: lastReason)
    }

    private func processTrack(
        index: Int,
        item: SubscribedTrackEntry,
        resolverIDs: [String],
        run: Run
    ) async {
        guard !Task.isCancelled, !run.stateBox.isDiskFullPaused else { return }

        let outcome = await attemptDownload(
            item: item,
            resolverIDs: resolverIDs,
            run: run,
            candidateFilter: { _ in true }
        )

        switch outcome {
        case .downloaded(let newTrack, let isYT):
            run.stateBox.markDownloaded(index: index, track: newTrack, isYouTubeFallback: isYT, replacing: nil)
            await publishDownload(newTrack, replacing: nil, run: run)
        case .unsuccessful where Task.isCancelled: break
        case .unsuccessful(let anyCandidatesFound, let lastReason):
            let finalStatus: PersistedSubscribedTrackStatus = anyCandidatesFound ? .failed : .notFound
            let shouldCheckpoint = run.stateBox.markFailure(
                index: index,
                key: item.key,
                status: finalStatus,
                reason: lastReason ?? (anyCandidatesFound ? "Download failed" : "Not found")
            )
            run.pace.changed()
            if shouldCheckpoint {
                let (itemsSnap, addedSnap) = run.stateBox.checkpointData()
                await run.onCheckpoint(itemsSnap, addedSnap)
            }
        }
    }

    private func processUpgradeTrack(
        index: Int,
        item: SubscribedTrackEntry,
        localTrack: LibraryTrack,
        resolverIDs: [String],
        run: Run
    ) async {
        guard !Task.isCancelled, !run.stateBox.isDiskFullPaused else { return }

        let outcome = await attemptDownload(
            item: item,
            resolverIDs: resolverIDs,
            run: run,
            candidateFilter: { cand in
                CandidateScorer.isStrictlyBetterUpgrade(
                    candidate: cand,
                    thanLocalExtension: localTrack.fileExtension,
                    localBitrateKbps: localTrack.bitrate,
                    localIsLossless: localTrack.isLossless,
                    wasYouTubeFallback: item.isYouTubeFallback,
                    policy: run.qualityPolicy
                )
            }
        )

        switch outcome {
        case .downloaded(let upgradedTrack, let isYT):
            run.stateBox.markDownloaded(index: index, track: upgradedTrack, isYouTubeFallback: isYT, replacing: localTrack.id)
            await publishDownload(upgradedTrack, replacing: localTrack.id, run: run)
        case .unsuccessful:
            run.stateBox.restoreAvailable(index: index)
            run.pace.changed()
        }
    }

}
