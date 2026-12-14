import Foundation

public struct PlaybackChapter: Equatable, Sendable {
    public var time: Double
    public var title: String
    public init(time: Double, title: String) { self.time = time; self.title = title }
}

