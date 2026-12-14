import Foundation
import PluginKit
import SubscriptionKit
import XCTest

final class SubscriptionReconciliationTests: XCTestCase {
    func testReconcileAssignsRemoteUIDQueuesFIFOForDuplicateTracks() {
        let dupRef = TrackRef(source: "spotify", sourceID: "dup", title: "Dup", artists: ["A"], remoteItemUID: "old-1")
        let otherRef = TrackRef(source: "spotify", sourceID: "other", title: "Other", artists: ["B"], remoteItemUID: "old-other")

        var entry = SubscriptionEntry(
            sourcePluginID: "spotify",
            sourceName: "Spotify",
            sourceURL: "https://open.spotify.com/playlist/pl-1",
            sourcePlaylistID: "pl-1",
            title: "Original",
            tracks: [
                SubscribedTrackEntry(key: "spotify:dup", trackRef: dupRef, position: 0),
                SubscribedTrackEntry(key: "spotify:other", trackRef: otherRef, position: 1),
                SubscribedTrackEntry(key: "spotify:dup#2", trackRef: dupRef, position: 2),
            ]
        )

        let fetched = PlaylistFetchResult(
            playlist: PluginKit.Playlist(
                source: "spotify",
                sourceID: "pl-1",
                title: "Remote Title",
                owner: "Alice",
                artworkURL: URL(string: "https://example.com/art.jpg"),
                revision: "remote-rev",
                description: "New desc",
                ownerURL: URL(string: "https://example.com/alice")
            ),
            tracks: [
                TrackRef(source: "spotify", sourceID: "dup", title: "Dup", artists: ["A"], remoteItemUID: ""),
                TrackRef(source: "spotify", sourceID: "dup", title: "Dup", artists: ["A"], remoteItemUID: "new-uid-1"),
                TrackRef(source: "spotify", sourceID: "other", title: "Other", artists: ["B"], remoteItemUID: nil),
                TrackRef(source: "spotify", sourceID: "dup", title: "Dup", artists: ["A"], remoteItemUID: "new-uid-2"),
            ]
        )

        let syncTime = Date(timeIntervalSince1970: 1_700_000_000)
        SubscriptionReconciliation.reconcileAfterMutation(&entry, fetched: fetched, followsDescription: true, now: syncTime)

        XCTAssertEqual(entry.tracks[0].trackRef.remoteItemUID, "new-uid-1")
        XCTAssertEqual(entry.tracks[1].trackRef.remoteItemUID, "old-other") // queue empty -> preserved
        XCTAssertEqual(entry.tracks[2].trackRef.remoteItemUID, "new-uid-2")
        XCTAssertEqual(entry.owner, "Alice")
        XCTAssertEqual(entry.description, "New desc")
        XCTAssertEqual(entry.ownerURL, URL(string: "https://example.com/alice"))
        XCTAssertEqual(entry.title, "Remote Title")
        XCTAssertEqual(entry.artworkURL, URL(string: "https://example.com/art.jpg"))
        XCTAssertEqual(entry.lastSyncedAt, syncTime)
        XCTAssertEqual(
            entry.revision,
            SubscriptionReconciliation.revision(title: "Remote Title", trackIDs: ["dup", "other", "dup"])
        )
    }

    func testReconcilePreservesExpectedTitleAndCoverAgainstRemoteLag() {
        var entry = SubscriptionEntry(
            sourcePluginID: "spotify",
            sourceName: "Spotify",
            sourceURL: "https://open.spotify.com/playlist/pl-1",
            sourcePlaylistID: "pl-1",
            title: "Renamed Locally",
            artworkURL: URL(string: "https://example.com/old.jpg"),
            artworkKey: "subcover-local",
            tracks: [
                SubscribedTrackEntry(
                    key: "spotify:t1",
                    trackRef: TrackRef(source: "spotify", sourceID: "t1", title: "One", artists: ["A"]),
                    position: 0
                )
            ]
        )

        let staleFetch = PlaylistFetchResult(
            playlist: PluginKit.Playlist(
                source: "spotify",
                sourceID: "pl-1",
                title: "Stale Remote Title",
                artworkURL: URL(string: "https://example.com/stale-remote.jpg"),
                revision: "stale-rev"
            ),
            tracks: []
        )

        let syncTime = Date(timeIntervalSince1970: 1_700_000_123)
        SubscriptionReconciliation.reconcileAfterMutation(
            &entry,
            fetched: staleFetch,
            followsDescription: true,
            expectedTitle: "Renamed Locally",
            expectedArtworkKey: "subcover-local",
            now: syncTime
        )

        XCTAssertEqual(entry.title, "Renamed Locally")
        XCTAssertEqual(entry.artworkKey, "subcover-local")
        XCTAssertEqual(entry.artworkURL, URL(string: "https://example.com/old.jpg"))
        XCTAssertEqual(
            entry.revision,
            SubscriptionReconciliation.revision(title: "Renamed Locally", trackIDs: ["t1"])
        )
    }

    func testReconcileFollowsDescriptionOnlyWhenEditableAndHandlesFailedRefetch() {
        // Non-editable description service keeps existing description even when remote omits it
        var entry = SubscriptionEntry(
            sourcePluginID: "custom",
            sourceName: "Custom",
            sourceURL: "https://example.com/pl",
            sourcePlaylistID: "pl",
            title: "Keep Title",
            description: "Local note",
            revision: "keep-rev"
        )

        let fetchWithoutDescription = PlaylistFetchResult(
            playlist: PluginKit.Playlist(source: "custom", sourceID: "pl", title: "", revision: "", description: nil),
            tracks: []
        )
        let t1 = Date(timeIntervalSince1970: 1_700_000_200)
        SubscriptionReconciliation.reconcileAfterMutation(&entry, fetched: fetchWithoutDescription, followsDescription: false, now: t1)
        XCTAssertEqual(entry.title, "Keep Title")
        XCTAssertEqual(entry.description, "Local note")
        XCTAssertEqual(entry.lastSyncedAt, t1)

        // Failed refetch only updates lastSyncedAt
        let t2 = Date(timeIntervalSince1970: 1_700_000_300)
        let prevRev = entry.revision
        SubscriptionReconciliation.reconcileAfterMutation(&entry, fetched: nil, followsDescription: false, expectedTitle: "Ignored", now: t2)
        XCTAssertEqual(entry.title, "Keep Title")
        XCTAssertEqual(entry.revision, prevRev)
        XCTAssertEqual(entry.lastSyncedAt, t2)
    }

    func testRevisionIsDeterministicAndSensitiveToOrderAndTitle() {
        let revA = SubscriptionReconciliation.revision(title: "Mix", trackIDs: ["a", "b"])
        let revA2 = SubscriptionReconciliation.revision(title: "Mix", trackIDs: ["a", "b"])
        let revReordered = SubscriptionReconciliation.revision(title: "Mix", trackIDs: ["b", "a"])
        let revRenamed = SubscriptionReconciliation.revision(title: "Mix 2", trackIDs: ["a", "b"])

        XCTAssertEqual(revA, revA2)
        XCTAssertEqual(revA.count, 64)
        XCTAssertNotEqual(revA, revReordered)
        XCTAssertNotEqual(revA, revRenamed)
    }

    func testRemoteMetadataOverridesApplyUntilExpiryThenEvict() {
        let id = UUID()
        var overrides = RemoteMetadataOverrides()
        let start = Date(timeIntervalSince1970: 1_700_000_000)

        overrides.setTitle("New Title", for: id, now: start, ttl: 10)
        overrides.setCoverKey("subcover-1", for: id, now: start, ttl: 10)

        // Within window (< 10s): overrides stale remote values
        var withinWindow = SubscriptionEntry(
            id: id,
            sourcePluginID: "spotify",
            sourceName: "Spotify",
            sourceURL: "https://open.spotify.com/playlist/1",
            title: "Stale Title",
            artworkKey: "old-cover"
        )
        overrides.applyActive(to: &withinWindow, now: start.addingTimeInterval(9.9))
        XCTAssertEqual(withinWindow.title, "New Title")
        XCTAssertEqual(withinWindow.artworkKey, "subcover-1")

        // Clear cover explicitly; title remains until expiry
        overrides.clearCoverKey(for: id)
        var afterClear = SubscriptionEntry(
            id: id,
            sourcePluginID: "spotify",
            sourceName: "Spotify",
            sourceURL: "https://open.spotify.com/playlist/1",
            title: "Stale Title",
            artworkKey: "remote-cover"
        )
        overrides.applyActive(to: &afterClear, now: start.addingTimeInterval(5))
        XCTAssertEqual(afterClear.title, "New Title")
        XCTAssertEqual(afterClear.artworkKey, "remote-cover")

        // At exact expiry (>= 10s): override is evicted and remote value stays
        var expired = SubscriptionEntry(
            id: id,
            sourcePluginID: "spotify",
            sourceName: "Spotify",
            sourceURL: "https://open.spotify.com/playlist/1",
            title: "Remote Catchup Title",
            artworkKey: "remote-cover"
        )
        overrides.applyActive(to: &expired, now: start.addingTimeInterval(10))
        XCTAssertEqual(expired.title, "Remote Catchup Title")
        XCTAssertEqual(expired.artworkKey, "remote-cover")
    }
}
