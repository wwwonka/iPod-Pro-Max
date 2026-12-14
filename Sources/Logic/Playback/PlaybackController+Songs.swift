/// What the lists ask: is this the song playing, and what a click on it does.
extension PlaybackController {
    public func isCurrent(_ song: TrackRow) -> Bool { track?.id == song.id }

    /// One of these songs is playing, not paused.
    public func isPlaying(oneOf songs: [TrackRow]) -> Bool { playing && songs.contains(where: isCurrent) }

    /// Pauses or resumes when one of these songs is the current one. Otherwise nothing is done and the
    /// caller starts them.
    public func toggle(ifCurrentIn songs: [TrackRow]) -> Bool {
        guard songs.contains(where: isCurrent) else { return false }
        toggle()
        return true
    }

    /// The song to start these with, in order or shuffled. Nil when none can be played.
    public func first(of songs: [TrackRow], shuffled: Bool) -> TrackRow? {
        let first = shuffled ? songs.filter { $0.path != nil }.randomElement() : songs.first { $0.path != nil }
        if first != nil, self.shuffled != shuffled { toggleShuffle() }
        return first
    }
}
