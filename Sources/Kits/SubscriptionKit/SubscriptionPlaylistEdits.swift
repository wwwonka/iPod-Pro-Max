import Foundation
import LibraryKit
import PluginKit

/// Pure editing decisions on a `SubscriptionEntry` and the upstream requests they produce.
public enum SubscriptionPlaylistEdits {
    /// Result of reordering tracks within a subscribed playlist, including anchor keys for
    /// resolving missing `remoteItemUID` values before pushing upstream.
    public struct ReorderPlan: Sendable, Equatable {
        public private(set) var entry: SubscriptionEntry
        public private(set) var request: PlaylistReorderRequest
        private let movedKeys: [String]
        private let beforeKey: String?
        private let afterKey: String?

        fileprivate init(
            entry: SubscriptionEntry,
            request: PlaylistReorderRequest,
            movedKeys: [String],
            beforeKey: String?,
            afterKey: String?
        ) {
            self.entry = entry
            self.request = request
            self.movedKeys = movedKeys
            self.beforeKey = beforeKey
            self.afterKey = afterKey
        }

        public var needsUIDBackfill: Bool {
            request.movedItemUIDs.count != movedKeys.count
        }

        /// Backfills missing `remoteItemUID` values from `fetchedTracks` into `entry` (if present)
        /// and updates the reorder request's moved and anchor UIDs when all moved keys resolve.
        public mutating func backfillUIDs(
            from fetchedTracks: [TrackRef],
            into entry: inout SubscriptionEntry?
        ) {
            var uidByKey: [String: String] = [:]
            for (idx, ref) in fetchedTracks.enumerated() {
                if let uid = ref.remoteItemUID {
                    uidByKey[SubscribedTrackEntry.makeKey(for: ref, position: idx)] = uid
                }
            }
            if var target = entry {
                for i in target.tracks.indices {
                    if let uid = uidByKey[target.tracks[i].key] {
                        target.tracks[i].trackRef.remoteItemUID = uid
                    }
                }
                entry = target
            }
            let updatedMoved = movedKeys.compactMap { uidByKey[$0] }
            if updatedMoved.count == movedKeys.count {
                request.movedItemUIDs = updatedMoved
                if let beforeKey { request.beforeItemUID = uidByKey[beforeKey] }
                if let afterKey { request.afterItemUID = uidByKey[afterKey] }
            }
        }
    }

    /// Moves `movedIDs` (matched by occurrence `key` or `libraryTrackID`) before `targetRow`,
    /// renumbers positions, and builds the upstream `PlaylistReorderRequest`.
    public static func reorder(
        _ entry: SubscriptionEntry,
        movedIDs: [String],
        toTargetRow targetRow: Int
    ) -> ReorderPlan? {
        let movedSet = Set(movedIDs)
        guard !movedSet.isEmpty else { return nil }

        let original = entry.tracks
        func isMoved(_ item: SubscribedTrackEntry) -> Bool {
            movedSet.contains(item.key) || (item.libraryTrackID.map { movedSet.contains($0.uuidString) } ?? false)
        }

        guard let firstOriginalIndex = original.firstIndex(where: isMoved) else { return nil }
        let clamped = max(0, min(original.count, targetRow))
        let beforeCount = original[..<clamped].filter(isMoved).count
        let orderedMoving = original.filter(isMoved)
        guard !orderedMoving.isEmpty else { return nil }

        var remaining = original.filter { !isMoved($0) }
        let insertAt = max(0, min(remaining.count, clamped - beforeCount))

        let atStart = (insertAt == 0)
        let atEnd = (insertAt == remaining.count)
        let beforeUID = (!atStart && !atEnd) ? remaining[insertAt].trackRef.remoteItemUID : nil
        let afterUID = (insertAt > 0) ? remaining[insertAt - 1].trackRef.remoteItemUID : nil

        remaining.insert(contentsOf: orderedMoving, at: insertAt)
        for idx in remaining.indices {
            remaining[idx].position = idx
        }

        var updated = entry
        updated.tracks = remaining

        let movedKeys = orderedMoving.map(\.key)
        let beforeKey = (!atStart && !atEnd) ? remaining[insertAt + orderedMoving.count].key : nil
        let afterKey = (!atStart && insertAt > 0) ? remaining[insertAt - 1].key : nil

        let request = PlaylistReorderRequest(
            playlistID: entry.sourcePlaylistID,
            movedItemUIDs: orderedMoving.compactMap(\.trackRef.remoteItemUID),
            beforeItemUID: beforeUID,
            afterItemUID: afterUID,
            atStart: atStart,
            atEnd: atEnd,
            rangeStart: firstOriginalIndex,
            rangeLength: orderedMoving.count,
            insertBefore: clamped
        )

        return ReorderPlan(
            entry: updated,
            request: request,
            movedKeys: movedKeys,
            beforeKey: beforeKey,
            afterKey: afterKey
        )
    }

    // MARK: - Remove

    /// Result of removing tracks from a subscribed playlist, including whether an upstream
    /// refetch is needed to re-sync remaining duplicates.
    public struct RemovePlan: Sendable, Equatable {
        public private(set) var entry: SubscriptionEntry
        public private(set) var request: PlaylistRemoveTracksRequest?
        public private(set) var hasRemainingDuplicate: Bool
    }

    /// Removes entries matching `rowIDs` (exact occurrence `key` first, `libraryTrackID` only
    /// when no exact key matches), renumbers remaining entries, and builds `PlaylistRemoveTracksRequest`.
    public static func remove(
        _ rowIDs: [String],
        from entry: SubscriptionEntry
    ) -> RemovePlan? {
        let removeSet = Set(rowIDs)
        guard !removeSet.isEmpty else { return nil }

        var removedEntries: [SubscribedTrackEntry] = []
        var remaining: [SubscribedTrackEntry] = []
        remaining.reserveCapacity(entry.tracks.count)

        // Match exact occurrence keys first; fall back to `libraryTrackID` only for callers passing UUIDs.
        let matchedAnyExactKey = entry.tracks.contains { removeSet.contains($0.key) }
        for item in entry.tracks {
            let matches = removeSet.contains(item.key)
                || (!matchedAnyExactKey && (item.libraryTrackID.map { removeSet.contains($0.uuidString) } ?? false))
            if matches {
                removedEntries.append(item)
            } else {
                var updated = item
                updated.position = remaining.count
                remaining.append(updated)
            }
        }
        guard !removedEntries.isEmpty else { return nil }

        var updatedEntry = entry
        updatedEntry.tracks = remaining

        let trackIDs = removedEntries.map(\.trackRef.sourceID).filter { !$0.isEmpty }
        let removedSourceIDSet = Set(trackIDs)
        let hasRemainingDuplicate = remaining.contains { removedSourceIDSet.contains($0.trackRef.sourceID) }
        let uids = removedEntries.compactMap(\.trackRef.remoteItemUID)

        let request: PlaylistRemoveTracksRequest? = (!trackIDs.isEmpty || !uids.isEmpty)
            ? PlaylistRemoveTracksRequest(
                playlistID: entry.sourcePlaylistID,
                trackIDs: trackIDs,
                itemUIDs: uids
            )
            : nil

        return RemovePlan(
            entry: updatedEntry,
            request: request,
            hasRemainingDuplicate: hasRemainingDuplicate
        )
    }

    // MARK: - Add

    /// Filtered local tracks and the upstream `PlaylistAddTracksRequest` for tracks not yet in the subscription.
    public struct AddPlan: Sendable, Equatable {
        public private(set) var tracks: [LibraryTrack]
        public private(set) var request: PlaylistAddTracksRequest
    }

    /// Result of applying a service's accepted tracks back onto a `SubscriptionEntry`.
    public struct AddOutcome: Sendable, Equatable {
        public private(set) var entry: SubscriptionEntry
        public private(set) var appendedTracks: [LibraryTrack]
    }

    /// Filters `trackIDs` to tracks existing in `availableTracks` that are not already followed in `entry`,
    /// deduplicates repeated IDs, and builds `PlaylistAddTracksRequest`.
    public static func prepareAdd(
        trackIDs: [String],
        from availableTracks: [LibraryTrack],
        to entry: SubscriptionEntry
    ) -> AddPlan? {
        let wantedUUIDs = trackIDs.compactMap(UUID.init(uuidString:))
        guard !wantedUUIDs.isEmpty else { return nil }

        let trackByID = Dictionary(availableTracks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var seen = Set(entry.tracks.compactMap(\.libraryTrackID))
        var chosen: [LibraryTrack] = []
        for id in wantedUUIDs where seen.insert(id).inserted {
            if let track = trackByID[id] {
                chosen.append(track)
            }
        }
        guard !chosen.isEmpty else { return nil }

        let inputs = chosen.map { track in
            PlaylistAddTrackInput(
                title: track.title,
                artist: track.artist ?? "",
                album: track.album,
                durationMs: track.durationMs > 0 ? track.durationMs : nil,
                isrc: nil
            )
        }
        let request = PlaylistAddTracksRequest(playlistID: entry.sourcePlaylistID, tracks: inputs)
        return AddPlan(tracks: chosen, request: request)
    }

    /// Appends the service-accepted matches onto `entry`, records any not-found summary on `lastError`,
    /// and returns the updated entry plus the appended local tracks.
    /// When `availableTrackIDs` is provided, tracks removed from the library while the request was
    /// in flight are recorded as `.notDownloaded` with `libraryTrackID: nil`.
    public static func applyAdded(
        _ result: PlaylistAddTracksResult,
        from plan: AddPlan,
        to entry: SubscriptionEntry,
        availableTrackIDs: Set<UUID>? = nil
    ) -> AddOutcome {
        var updated = entry
        var nextPos = updated.tracks.count
        var appendedTracks: [LibraryTrack] = []

        for item in result.added {
            guard plan.tracks.indices.contains(item.index) else { continue }
            let localTrack = plan.tracks[item.index]
            let isAvailable = availableTrackIDs?.contains(localTrack.id) ?? true
            let key = SubscribedTrackEntry.makeKey(for: item.matchedTrack, position: nextPos)
            let newEntry = SubscribedTrackEntry(
                key: key,
                trackRef: item.matchedTrack,
                position: nextPos,
                libraryTrackID: isAvailable ? localTrack.id : nil,
                status: isAvailable ? .available : .pending,
                isYouTubeFallback: false
            )
            updated.tracks.append(newEntry)
            if isAvailable { appendedTracks.append(localTrack) }
            nextPos += 1
        }

        if result.notFoundTitles.isEmpty {
            updated.lastError = nil
        } else {
            let serviceName = updated.sourceName.isEmpty ? "this service" : updated.sourceName
            let listed = result.notFoundTitles.prefix(3).joined(separator: ", ")
            let suffix = result.notFoundTitles.count > 3 ? " (+\(result.notFoundTitles.count - 3) more)" : ""
            updated.lastError = "Added \(result.added.count) track(s); not found on \(serviceName): \(listed)\(suffix)."
        }

        return AddOutcome(entry: updated, appendedTracks: appendedTracks)
    }

    // MARK: - Metadata Edits

    public struct RenamePlan: Sendable, Equatable {
        public private(set) var entry: SubscriptionEntry
        public private(set) var request: PlaylistRenameRequest
    }

    /// Trims `rawName`, returning `nil` if empty, and updates `entry.title` with the rename request.
    public static func rename(_ entry: SubscriptionEntry, to rawName: String) -> RenamePlan? {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var updated = entry
        updated.title = trimmed
        return RenamePlan(
            entry: updated,
            request: PlaylistRenameRequest(playlistID: entry.sourcePlaylistID, name: trimmed)
        )
    }

    public struct DescriptionPlan: Sendable, Equatable {
        public private(set) var entry: SubscriptionEntry
        public private(set) var request: PlaylistDescriptionRequest
    }

    /// Trims `rawText`, returning `nil` if unchanged, and updates `entry.description` with the request.
    public static func setDescription(_ entry: SubscriptionEntry, to rawText: String) -> DescriptionPlan? {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (entry.description ?? "") != text else { return nil }
        var updated = entry
        updated.description = text.isEmpty ? nil : text
        return DescriptionPlan(
            entry: updated,
            request: PlaylistDescriptionRequest(playlistID: entry.sourcePlaylistID, description: text)
        )
    }
}
