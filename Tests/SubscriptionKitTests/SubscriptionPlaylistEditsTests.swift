import Foundation
import LibraryKit
import PluginKit
import SubscriptionKit
import XCTest

final class SubscriptionPlaylistEditsTests: XCTestCase {
    // MARK: - Reorder

    func testReorderMiddleClampingAndAnchors() throws {
        let sub = makeSubscription(trackIDs: ["t0", "t1", "t2", "t3"], uids: ["u0", "u1", "u2", "u3"])

        // Move index 0 before row 3 -> [t1, t2, t0, t3]
        let plan = try XCTUnwrap(SubscriptionPlaylistEdits.reorder(sub, movedIDs: ["spotify:t0"], toTargetRow: 3))
        XCTAssertEqual(plan.entry.tracks.map(\.trackRef.sourceID), ["t1", "t2", "t0", "t3"])
        XCTAssertEqual(plan.entry.tracks.map(\.position), [0, 1, 2, 3])
        XCTAssertFalse(plan.needsUIDBackfill)
        XCTAssertEqual(plan.request.playlistID, "pl-remote")
        XCTAssertEqual(plan.request.movedItemUIDs, ["u0"])
        XCTAssertEqual(plan.request.beforeItemUID, "u3")
        XCTAssertEqual(plan.request.afterItemUID, "u2")
        XCTAssertFalse(plan.request.atStart)
        XCTAssertFalse(plan.request.atEnd)
        XCTAssertEqual(plan.request.rangeStart, 0)
        XCTAssertEqual(plan.request.rangeLength, 1)
        XCTAssertEqual(plan.request.insertBefore, 3)
    }

    func testReorderToStartAndEndClampsOutOfBounds() throws {
        let sub = makeSubscription(trackIDs: ["t0", "t1", "t2"], uids: ["u0", "u1", "u2"])

        // Move last track to negative target row -> clamps to 0, atStart = true
        let toStart = try XCTUnwrap(SubscriptionPlaylistEdits.reorder(sub, movedIDs: ["spotify:t2"], toTargetRow: -10))
        XCTAssertEqual(toStart.entry.tracks.map(\.trackRef.sourceID), ["t2", "t0", "t1"])
        XCTAssertEqual(toStart.entry.tracks.map(\.position), [0, 1, 2])
        XCTAssertTrue(toStart.request.atStart)
        XCTAssertFalse(toStart.request.atEnd)
        XCTAssertNil(toStart.request.beforeItemUID)
        XCTAssertNil(toStart.request.afterItemUID)
        XCTAssertEqual(toStart.request.insertBefore, 0)

        // Move first track past end -> clamps to count, atEnd = true
        let toEnd = try XCTUnwrap(SubscriptionPlaylistEdits.reorder(sub, movedIDs: ["spotify:t0"], toTargetRow: 99))
        XCTAssertEqual(toEnd.entry.tracks.map(\.trackRef.sourceID), ["t1", "t2", "t0"])
        XCTAssertEqual(toEnd.entry.tracks.map(\.position), [0, 1, 2])
        XCTAssertFalse(toEnd.request.atStart)
        XCTAssertTrue(toEnd.request.atEnd)
        XCTAssertNil(toEnd.request.beforeItemUID)
        XCTAssertEqual(toEnd.request.afterItemUID, "u2")
        XCTAssertEqual(toEnd.request.insertBefore, 3)
    }

    func testReorderAllTracksToStartHandlesEmptyRemaining() throws {
        let sub = makeSubscription(trackIDs: ["t0", "t1"], uids: ["u0", "u1"])

        let plan = try XCTUnwrap(SubscriptionPlaylistEdits.reorder(sub, movedIDs: ["spotify:t0", "spotify:t1"], toTargetRow: 0))
        XCTAssertEqual(plan.entry.tracks.map(\.trackRef.sourceID), ["t0", "t1"])
        XCTAssertTrue(plan.request.atStart)
        XCTAssertTrue(plan.request.atEnd)
        XCTAssertNil(plan.request.beforeItemUID)
        XCTAssertNil(plan.request.afterItemUID)
    }

    func testReorderMultiSelectionByLibraryTrackIDPreservesRelativeOrder() throws {
        let id0 = UUID()
        let id2 = UUID()
        var sub = makeSubscription(trackIDs: ["t0", "t1", "t2", "t3"], uids: ["u0", "u1", "u2", "u3"])
        sub.tracks[0].libraryTrackID = id0
        sub.tracks[2].libraryTrackID = id2

        // Pass IDs reversed; relative playlist order [t0, t2] must be preserved
        let plan = try XCTUnwrap(SubscriptionPlaylistEdits.reorder(sub, movedIDs: [id2.uuidString, id0.uuidString], toTargetRow: 4))
        XCTAssertEqual(plan.entry.tracks.map(\.trackRef.sourceID), ["t1", "t3", "t0", "t2"])
        XCTAssertEqual(plan.request.movedItemUIDs, ["u0", "u2"])
        XCTAssertEqual(plan.request.afterItemUID, "u3")
        XCTAssertTrue(plan.request.atEnd)
        XCTAssertEqual(plan.request.rangeStart, 0)
        XCTAssertEqual(plan.request.rangeLength, 2)
    }

    func testReorderBackfillsMissingRemoteItemUIDs() throws {
        let sub = makeSubscription(trackIDs: ["t0", "t1", "t2"], uids: [nil, nil, nil])
        var plan = try XCTUnwrap(SubscriptionPlaylistEdits.reorder(sub, movedIDs: ["spotify:t0"], toTargetRow: 2))
        XCTAssertTrue(plan.needsUIDBackfill)
        XCTAssertEqual(plan.request.movedItemUIDs, [])
        XCTAssertNil(plan.request.beforeItemUID)
        XCTAssertNil(plan.request.afterItemUID)

        let fetchedRefs = [
            TrackRef(source: "spotify", sourceID: "t0", title: "Song 0", artists: ["A"], remoteItemUID: "uid-0"),
            TrackRef(source: "spotify", sourceID: "t1", title: "Song 1", artists: ["A"], remoteItemUID: "uid-1"),
            TrackRef(source: "spotify", sourceID: "t2", title: "Song 2", artists: ["A"], remoteItemUID: "uid-2"),
        ]
        var liveEntry: SubscriptionEntry? = plan.entry
        plan.backfillUIDs(from: fetchedRefs, into: &liveEntry)

        XCTAssertFalse(plan.needsUIDBackfill)
        XCTAssertEqual(plan.request.movedItemUIDs, ["uid-0"])
        XCTAssertEqual(plan.request.afterItemUID, "uid-1")
        XCTAssertEqual(plan.request.beforeItemUID, "uid-2")
        XCTAssertEqual(liveEntry?.tracks.compactMap(\.trackRef.remoteItemUID), ["uid-1", "uid-0", "uid-2"])
    }

    func testReorderBackfillLeavesRequestUntouchedWhenFetchedLacksMovedUID() throws {
        let sub = makeSubscription(trackIDs: ["t0", "t1"], uids: [nil, "u1"])
        var plan = try XCTUnwrap(SubscriptionPlaylistEdits.reorder(sub, movedIDs: ["spotify:t0"], toTargetRow: 2))
        XCTAssertTrue(plan.needsUIDBackfill)

        let incompleteFetch = [
            TrackRef(source: "spotify", sourceID: "t0", title: "Song 0", artists: ["A"], remoteItemUID: nil),
            TrackRef(source: "spotify", sourceID: "t1", title: "Song 1", artists: ["A"], remoteItemUID: "u1-new"),
        ]
        var liveEntry: SubscriptionEntry? = nil
        plan.backfillUIDs(from: incompleteFetch, into: &liveEntry)
        XCTAssertTrue(plan.needsUIDBackfill)
        XCTAssertEqual(plan.request.movedItemUIDs, [])
        XCTAssertEqual(plan.request.afterItemUID, "u1")
    }

    func testReorderReturnsNilForEmptyOrUnknownIDs() {
        let sub = makeSubscription(trackIDs: ["t0", "t1"], uids: ["u0", "u1"])
        XCTAssertNil(SubscriptionPlaylistEdits.reorder(sub, movedIDs: [], toTargetRow: 0))
        XCTAssertNil(SubscriptionPlaylistEdits.reorder(sub, movedIDs: ["missing"], toTargetRow: 0))
    }

    func testReorderDuplicateSongByExactKeyMovesOnlyTargetedOccurrence() throws {
        let sharedLibraryID = UUID()
        let ref = TrackRef(source: "spotify", sourceID: "dup", title: "Dup", artists: ["A"], remoteItemUID: "u-first")
        var refSecond = ref
        refSecond.remoteItemUID = "u-second"
        let sub = SubscriptionEntry(
            sourcePluginID: "spotify",
            sourceName: "Spotify",
            sourceURL: "https://open.spotify.com/playlist/pl-remote",
            sourcePlaylistID: "pl-remote",
            title: "Duplicates",
            tracks: [
                SubscribedTrackEntry(key: "spotify:dup", trackRef: ref, position: 0, libraryTrackID: sharedLibraryID),
                SubscribedTrackEntry(key: "spotify:other", trackRef: TrackRef(source: "spotify", sourceID: "other", title: "Other", artists: ["B"], remoteItemUID: "u-mid"), position: 1),
                SubscribedTrackEntry(key: "spotify:dup#2", trackRef: refSecond, position: 2, libraryTrackID: sharedLibraryID),
            ]
        )

        let plan = try XCTUnwrap(SubscriptionPlaylistEdits.reorder(sub, movedIDs: ["spotify:dup#2"], toTargetRow: 0))
        XCTAssertEqual(plan.entry.tracks.map(\.key), ["spotify:dup#2", "spotify:dup", "spotify:other"])
        XCTAssertEqual(plan.entry.tracks.map(\.position), [0, 1, 2])
        XCTAssertEqual(plan.request.movedItemUIDs, ["u-second"])
        XCTAssertTrue(plan.request.atStart)
    }

    // MARK: - Remove

    func testRemovePrefersExactKeyOverLibraryFallbackAndDetectsRemainingDuplicate() throws {
        let sharedLibraryID = UUID()
        let ref1 = TrackRef(source: "spotify", sourceID: "dup", title: "Dup", artists: ["A"], remoteItemUID: "uid-1")
        let ref2 = TrackRef(source: "spotify", sourceID: "dup", title: "Dup", artists: ["A"], remoteItemUID: "uid-2")
        let ref3 = TrackRef(source: "spotify", sourceID: "other", title: "Other", artists: ["B"], remoteItemUID: "uid-3")

        let sub = SubscriptionEntry(
            sourcePluginID: "spotify",
            sourceName: "Spotify",
            sourceURL: "https://open.spotify.com/playlist/pl-remote",
            sourcePlaylistID: "pl-remote",
            title: "Duplicates",
            tracks: [
                SubscribedTrackEntry(key: "spotify:dup", trackRef: ref1, position: 0, libraryTrackID: sharedLibraryID),
                SubscribedTrackEntry(key: "spotify:other", trackRef: ref3, position: 1),
                SubscribedTrackEntry(key: "spotify:dup#2", trackRef: ref2, position: 2, libraryTrackID: sharedLibraryID),
            ]
        )

        // Exact key removes only the targeted duplicate and marks hasRemainingDuplicate = true
        let plan = try XCTUnwrap(SubscriptionPlaylistEdits.remove(["spotify:dup#2", sharedLibraryID.uuidString], from: sub))
        XCTAssertEqual(plan.entry.tracks.map(\.key), ["spotify:dup", "spotify:other"])
        XCTAssertEqual(plan.entry.tracks.map(\.position), [0, 1])
        XCTAssertTrue(plan.hasRemainingDuplicate)
        XCTAssertEqual(plan.request?.playlistID, "pl-remote")
        XCTAssertEqual(plan.request?.trackIDs, ["dup"])
        XCTAssertEqual(plan.request?.itemUIDs, ["uid-2"])
    }

    func testRemoveFallsBackToLibraryTrackIDWhenNoExactKeyMatches() throws {
        let id1 = UUID()
        var sub = makeSubscription(trackIDs: ["t0", "t1", "t2"], uids: ["u0", "u1", "u2"])
        sub.tracks[1].libraryTrackID = id1

        let plan = try XCTUnwrap(SubscriptionPlaylistEdits.remove([id1.uuidString], from: sub))
        XCTAssertEqual(plan.entry.tracks.map(\.trackRef.sourceID), ["t0", "t2"])
        XCTAssertEqual(plan.entry.tracks.map(\.position), [0, 1])
        XCTAssertFalse(plan.hasRemainingDuplicate)
        XCTAssertEqual(plan.request?.trackIDs, ["t1"])
        XCTAssertEqual(plan.request?.itemUIDs, ["u1"])
    }

    func testRemoveWithoutSourceIDOrUIDReturnsNilRequest() throws {
        let ref = TrackRef(source: "local", sourceID: "", title: "Local Only", artists: ["Artist"], remoteItemUID: nil)
        let sub = SubscriptionEntry(
            sourcePluginID: "spotify",
            sourceName: "Spotify",
            sourceURL: "https://open.spotify.com/playlist/pl-remote",
            sourcePlaylistID: "pl-remote",
            title: "Local",
            tracks: [
                SubscribedTrackEntry(key: SubscribedTrackEntry.makeKey(for: ref, position: 0), trackRef: ref, position: 0)
            ]
        )

        let plan = try XCTUnwrap(SubscriptionPlaylistEdits.remove([sub.tracks[0].key], from: sub))
        XCTAssertTrue(plan.entry.tracks.isEmpty)
        XCTAssertNil(plan.request)
        XCTAssertFalse(plan.hasRemainingDuplicate)
    }

    func testRemoveReturnsNilWhenNothingMatches() {
        let sub = makeSubscription(trackIDs: ["t0"], uids: ["u0"])
        XCTAssertNil(SubscriptionPlaylistEdits.remove([], from: sub))
        XCTAssertNil(SubscriptionPlaylistEdits.remove(["nonexistent"], from: sub))
    }

    // MARK: - Add

    func testPrepareAddDropsAlreadyFollowedAndDuplicateIDsAndBuildsInputs() throws {
        let existingID = UUID()
        let newID1 = UUID()
        let newID2 = UUID()
        let missingID = UUID()

        var sub = makeSubscription(trackIDs: ["t0"], uids: ["u0"])
        sub.tracks[0].libraryTrackID = existingID

        let tExisting = LibraryTrack(id: existingID, path: "/music/0.mp3", title: "Existing", artist: "Artist 0", durationMs: 180_000, fileExtension: "mp3")
        let tNew1 = LibraryTrack(id: newID1, path: "/music/1.mp3", title: "New One", artist: "Artist 1", album: "Album 1", durationMs: 210_000, fileExtension: "mp3")
        let tNew2 = LibraryTrack(id: newID2, path: "/music/2.mp3", title: "New Two", artist: nil, album: nil, durationMs: 0, fileExtension: "mp3")

        let plan = try XCTUnwrap(SubscriptionPlaylistEdits.prepareAdd(
            trackIDs: ["not-a-uuid", existingID.uuidString, newID1.uuidString, newID1.uuidString, missingID.uuidString, newID2.uuidString],
            from: [tExisting, tNew1, tNew2],
            to: sub
        ))

        XCTAssertEqual(plan.tracks.map(\.id), [newID1, newID2])
        XCTAssertEqual(plan.request.playlistID, "pl-remote")
        XCTAssertEqual(plan.request.tracks, [
            PlaylistAddTrackInput(title: "New One", artist: "Artist 1", album: "Album 1", durationMs: 210_000, isrc: nil),
            PlaylistAddTrackInput(title: "New Two", artist: "", album: nil, durationMs: nil, isrc: nil),
        ])
    }

    func testPrepareAddReturnsNilWhenNoEligibleTracksRemain() {
        let existingID = UUID()
        var sub = makeSubscription(trackIDs: ["t0"], uids: ["u0"])
        sub.tracks[0].libraryTrackID = existingID
        let tExisting = LibraryTrack(id: existingID, path: "/music/0.mp3", title: "Existing", fileExtension: "mp3")

        XCTAssertNil(SubscriptionPlaylistEdits.prepareAdd(trackIDs: [], from: [tExisting], to: sub))
        XCTAssertNil(SubscriptionPlaylistEdits.prepareAdd(trackIDs: [existingID.uuidString, "bad-uuid"], from: [tExisting], to: sub))
    }

    func testApplyAddedAppendsAcceptedTracksAndFormatsNotFoundSummary() throws {
        var sub = makeSubscription(trackIDs: ["t0"], uids: ["u0"])
        sub.lastError = "Old error"

        let id1 = UUID()
        let id2 = UUID()
        let t1 = LibraryTrack(id: id1, path: "/music/1.mp3", title: "Found Song", fileExtension: "mp3")
        let t2 = LibraryTrack(id: id2, path: "/music/2.mp3", title: "Also Missing", fileExtension: "mp3")
        let plan = try XCTUnwrap(SubscriptionPlaylistEdits.prepareAdd(
            trackIDs: [id1.uuidString, id2.uuidString],
            from: [t1, t2],
            to: sub
        ))

        // 1. All found -> clears lastError
        let matchedRef = TrackRef(source: "spotify", sourceID: "remote-1", title: "Found Song", artists: ["Artist"], remoteItemUID: "uid-new")
        let allFound = SubscriptionPlaylistEdits.applyAdded(
            PlaylistAddTracksResult(added: [PlaylistAddedTrackResult(index: 0, matchedTrack: matchedRef)], notFoundTitles: []),
            from: plan,
            to: sub
        )
        XCTAssertNil(allFound.entry.lastError)
        XCTAssertEqual(allFound.appendedTracks.map(\.id), [id1])
        XCTAssertEqual(allFound.entry.tracks.count, 2)
        XCTAssertEqual(allFound.entry.tracks[1].position, 1)
        XCTAssertEqual(allFound.entry.tracks[1].key, "spotify:remote-1")
        XCTAssertEqual(allFound.entry.tracks[1].libraryTrackID, id1)
        XCTAssertEqual(allFound.entry.tracks[1].status, .available)

        // 2. <= 3 not found -> lists all without (+N more)
        let fewNotFound = SubscriptionPlaylistEdits.applyAdded(
            PlaylistAddTracksResult(
                added: [PlaylistAddedTrackResult(index: 99, matchedTrack: matchedRef), PlaylistAddedTrackResult(index: 0, matchedTrack: matchedRef)],
                notFoundTitles: ["Miss A", "Miss B", "Miss C"]
            ),
            from: plan,
            to: sub
        )
        XCTAssertEqual(fewNotFound.appendedTracks.map(\.id), [id1])
        XCTAssertEqual(fewNotFound.entry.lastError, "Added 2 track(s); not found on Spotify: Miss A, Miss B, Miss C.")

        // 3. > 3 not found -> truncates to first 3 + (+N more)
        let manyNotFound = SubscriptionPlaylistEdits.applyAdded(
            PlaylistAddTracksResult(
                added: [PlaylistAddedTrackResult(index: 0, matchedTrack: matchedRef)],
                notFoundTitles: ["Miss 1", "Miss 2", "Miss 3", "Miss 4", "Miss 5"]
            ),
            from: plan,
            to: sub
        )
        XCTAssertEqual(manyNotFound.entry.lastError, "Added 1 track(s); not found on Spotify: Miss 1, Miss 2, Miss 3 (+2 more).")
    }

    // MARK: - Metadata Edits

    func testRenameAndSetDescriptionTrimAndRejectNoOps() throws {
        var sub = makeSubscription(trackIDs: ["t0"], uids: ["u0"])
        XCTAssertNil(SubscriptionPlaylistEdits.rename(sub, to: "   \n  "))

        let renamed = try XCTUnwrap(SubscriptionPlaylistEdits.rename(sub, to: "  Road Trip  "))
        XCTAssertEqual(renamed.entry.title, "Road Trip")
        XCTAssertEqual(renamed.request, PlaylistRenameRequest(playlistID: "pl-remote", name: "Road Trip"))

        XCTAssertNil(SubscriptionPlaylistEdits.setDescription(sub, to: "   "))
        let setDesc = try XCTUnwrap(SubscriptionPlaylistEdits.setDescription(sub, to: "  Summer vibes  "))
        XCTAssertEqual(setDesc.entry.description, "Summer vibes")
        XCTAssertEqual(setDesc.request, PlaylistDescriptionRequest(playlistID: "pl-remote", description: "Summer vibes"))

        sub.description = "Summer vibes"
        XCTAssertNil(SubscriptionPlaylistEdits.setDescription(sub, to: "Summer vibes"))
        let cleared = try XCTUnwrap(SubscriptionPlaylistEdits.setDescription(sub, to: "  "))
        XCTAssertNil(cleared.entry.description)
        XCTAssertEqual(cleared.request, PlaylistDescriptionRequest(playlistID: "pl-remote", description: ""))
    }

    // MARK: - Helpers

    private func makeSubscription(trackIDs: [String], uids: [String?]) -> SubscriptionEntry {
        let tracks = zip(trackIDs, uids).enumerated().map { idx, pair in
            let (sid, uid) = pair
            let ref = TrackRef(
                source: "spotify",
                sourceID: sid,
                title: "Song \(idx)",
                artists: ["Artist"],
                remoteItemUID: uid
            )
            return SubscribedTrackEntry(
                key: SubscribedTrackEntry.makeKey(for: ref, position: idx),
                trackRef: ref,
                position: idx,
                status: .pending
            )
        }
        return SubscriptionEntry(
            sourcePluginID: "spotify",
            sourceName: "Spotify",
            sourceURL: "https://open.spotify.com/playlist/pl-remote",
            sourcePlaylistID: "pl-remote",
            title: "My Playlist",
            tracks: tracks
        )
    }
}
