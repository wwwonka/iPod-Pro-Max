import Foundation
import MediaKit

public struct PlayerScrub: Sendable {
    public private(set) var trackID: String?
    public private(set) var proposed: Double?
    public init() {}
    public mutating func begin(trackID: String, position: Double) { self.trackID = trackID; proposed = position }
    public mutating func update(fraction: Double, duration: Double, width: Double, chapters: [PlaybackChapter]) {
        guard trackID != nil, duration.isFinite, duration > 0, fraction.isFinite else { return }
        var target = min(1, max(0, fraction)) * duration
        if width > 0, let chapter = chapters.min(by: { abs($0.time - target) < abs($1.time - target) }),
           abs(chapter.time - target) / duration * width <= 6 { target = chapter.time }
        proposed = min(duration, max(0, target))
    }
    public mutating func finish(currentTrackID: String?) -> Double? {
        defer { cancel() }
        return currentTrackID == trackID ? proposed : nil
    }
    public mutating func cancel() { trackID = nil; proposed = nil }
}

