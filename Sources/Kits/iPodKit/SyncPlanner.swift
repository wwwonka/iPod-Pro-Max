import Foundation
import LibraryKit

struct SyncPlan {
    enum Media {
        case track(LibraryTrack)
        case episode(PodcastShow, PodcastEpisode)
    }

    struct Addition {
        let media: Media
        let source: URL
        let estimatedSize: Int64
    }

    var additions: [Addition] = []
    var removals: [IPodTrack] = []
    var trackIDByDBID: [UInt64: UUID] = [:]
    var episodeIDByDBID: [UInt64: UUID] = [:]
    var keptCount = 0
    var bytesNeeded: Int64 = 0
    var wantPhotos = false
    var failedMessages: [String] = []
    var notes: [String] = []

    func checkSpace(_ stats: IPodDevice.VolumeStats) throws {
        let margin: Int64 = 48 * 1024 * 1024
        let bytesFreed = removals.reduce(Int64(0)) { $0 + Int64($1.fileSize) }
        if stats.total > 0, bytesNeeded + margin > stats.free + bytesFreed {
            throw SyncError.notEnoughSpace(needed: bytesNeeded + margin, available: stats.free + bytesFreed)
        }
    }
}

/// Plans from file observations supplied by the sync engine. It performs no filesystem operations.
enum SyncPlanner {
    struct TrackInput {
        let track: LibraryTrack
        let sourceExists: Bool
        let onDevice: UInt64?
        let needsLyricsFix: Bool
    }

    struct EpisodeInput {
        let show: PodcastShow
        let episode: PodcastEpisode
        let source: URL
        let onDevice: UInt64?
        let fileSize: Int64
    }

    static func build(
        tracks: [TrackInput], episodes: [EpisodeInput], deviceTracks: [IPodTrack], record: DeviceSyncRecord,
        options: SyncOptions, photoBytes: Int64?
    ) -> SyncPlan {
        var plan = SyncPlan()
        for input in tracks {
            let track = input.track
            guard input.sourceExists else {
                plan.failedMessages.append("Missing file: \(track.title)")
                continue
            }
            if let dbid = input.onDevice {
                if !options.additiveOnly && input.needsLyricsFix {
                    plan.notes.append("Re-copying “\(track.title)” to fix its lyrics tag on this iPod.")
                } else {
                    plan.trackIDByDBID[dbid] = track.id
                    continue
                }
            }
            plan.additions.append(.init(media: .track(track), source: track.url, estimatedSize: estimatedSize(track)))
        }

        for input in episodes {
            if let dbid = input.onDevice {
                plan.episodeIDByDBID[dbid] = input.episode.id
            } else {
                plan.additions.append(.init(media: .episode(input.show, input.episode), source: input.source,
                                            estimatedSize: max(input.fileSize, 1)))
            }
        }

        let desiredDBIDs = Set(plan.trackIDByDBID.keys).union(plan.episodeIDByDBID.keys)
        let ownedDBIDs = Set(record.trackDBIDs.values).union(record.episodeDBIDs.values)
        for track in deviceTracks where !options.additiveOnly && !desiredDBIDs.contains(track.dbid) {
            // All unowned tracks follow removeUnknownTracks, including those owned by another host.
            if ownedDBIDs.contains(track.dbid) || options.removeUnknownTracks {
                plan.removals.append(track)
            } else {
                plan.keptCount += 1
            }
        }

        plan.bytesNeeded = plan.additions.reduce(photoBytes ?? 0) { $0 + $1.estimatedSize }
        plan.wantPhotos = photoBytes != nil
        plan.notes.append("Plan: add \(plan.additions.count), remove \(plan.removals.count), keep \(desiredDBIDs.count).")
        return plan
    }

    private static func estimatedSize(_ track: LibraryTrack) -> Int64 {
        let estimate: Int64
        if track.isVideo {
            estimate = Int64(Double(track.durationMs) / 1000 * Double(IPodVideo.videoBitrate + IPodVideo.audioBitrate) / 8)
        } else if track.needsTranscode {
            estimate = Int64(Double(track.durationMs) / 1000 * 256_000 / 8)
        } else {
            estimate = track.fileSize
        }
        return max(estimate, 1)
    }
}
