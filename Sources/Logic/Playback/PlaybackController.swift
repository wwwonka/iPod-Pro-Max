import PlaybackKit
import Foundation
import MediaKit

/// Only the player subtree observes this object. Time updates never invalidate library state.
@MainActor public final class PlaybackController {
    public let didChange = ChangeSignal()
    public private(set) var track: TrackRow? { didSet { didChange.send() } }
    public private(set) var playing = false { didSet { didChange.send() } }
    public private(set) var position = 0.0 { didSet { didChange.send() } }
    public private(set) var duration = 0.0 { didSet { didChange.send() } }
    public private(set) var volume = 0.8 { didSet { didChange.send() } }
    public private(set) var shuffled = false { didSet { didChange.send() } }
    public private(set) var repeatMode: PlaybackQueue.RepeatMode = .off { didSet { didChange.send() } }
    public private(set) var error = "" { didSet { didChange.send() } }
    public private(set) var samples: [Float] = [] { didSet { didChange.send() } }
    public private(set) var rate = 1.0 { didSet { didChange.send() } }
    public private(set) var queueRevision = 0 { didSet { didChange.send() } }
    public private(set) var transportAnimationNonce = 0
    public private(set) var queueRows: [TrackRow] = []
    /// What the controller needs from the app, set once at launch: the only seam to the rest of it.
    public struct Host {
        /// The queue was replaced or emptied.
        public var didReset: () -> Void = {}
        /// Rows entered the queue (to remember where playback came from).
        public var didEnqueue: ([TrackRow]) -> Void = { _ in }
        /// The songs dropped on the queue, from their ids, and the folder of their covers.
        var songs: ([String]) -> (rows: [TrackRow], covers: URL?) = { _ in ([], nil) }
        /// The spectrum of this track, as far as it is known.
        var didAnalyze: (PlayerSpectrum, String) -> Void = { _, _ in }
        /// A track started (true) or playback closed (false).
        public var presenceChanged: (Bool) -> Void = { _ in }
    }
    public var host = Host()
    /// Where the cover of each queued song is: in the library it came from, on this Mac or on an iPod.
    private var covers: [String: URL] = [:]
    private var engineStorage: AudioEngine?
    public var activeEngine: AudioEngine? { engineStorage }
    private var session: (any MediaSession)?
    private var sessionFactory: @MainActor () -> any MediaSession = {
        #if os(macOS)
        if ProcessInfo.processInfo.environment["IPPM_PLAYER_QA"] != nil || (ProcessInfo.processInfo.environment["IPPM_PLAYER_PREVIEW"] == nil && ProcessInfo.processInfo.environment["IPPM_CHECK_PLAYER"] == nil) { return Playback.makeMediaSession() }
        #endif
        return SimulatedMediaSession()
    }
    private var spokenRates: [PlaybackContentKind: Double] = [:]
    private var replacingTrack = false
    /// Position, duration, rate and pending seek (shared, tested in PlaybackKit); the published
    /// fields above mirror it for the views.
    private var clock = PlaybackClock()
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    private func publishClock() {
        if position != clock.position { position = clock.position }
        if duration != clock.duration { duration = clock.duration }
        if rate != clock.rate { rate = clock.rate }
        if playing != clock.playing { playing = clock.playing }
    }
    private var visible = true
    private var unmutedVolume = 0.8
    private var engine: AudioEngine {
        if let engineStorage { return engineStorage }
        let created = Playback.makeEngine()
        configure(created)
        created.setVisible(visible)
        return created
    }
    private var queue = PlaybackQueue()
    private var rows: [String: TrackRow] = [:]
    private var generation = 0
    private var analysis: Task<Void, Never>?

    public init() {}
    public init(engine: AudioEngine, session: (any MediaSession)? = nil) {
        self.session = session; sessionFactory = { SimulatedMediaSession() }
        configure(engine); configureSessionCommands()
    }
    public func requestTransportAnimation() { transportAnimationNonce += 1 }
    private func configureSessionCommands() {
        session?.onCommand = { [weak self] command in
            guard let self, self.track != nil else { return }
            if ProcessInfo.processInfo.environment["IPPM_PLAYER_QA"] != nil { log("[media QA] command: \(command)") }
            switch command {
            case .play: self.requestTransportAnimation(); self.setPlaying(true)
            case .pause: self.requestTransportAnimation(); self.setPlaying(false)
            case .toggle: self.requestTransportAnimation(); self.toggle()
            case .next: self.next()
            case .previous: self.previous()
            case .seek(let value): self.seek(value)
            case .skip(let amount): self.seek(self.exactPosition + amount)
            }
        }
    }
    public var exactPosition: Double {
        clock.current(at: now, enginePosition: engineStorage?.currentPosition)
    }
    private func publishSession(positionOverride: Double? = nil) {
        if session == nil, track != nil { session = sessionFactory(); configureSessionCommands() }
        guard let session else { return }
        guard let track else { session.publish(MediaSessionState()); return }
        session.publish(MediaSessionState(title: track.playbackTitle ?? track.title, artist: track.artist, album: track.album,
            artworkURL: cover(of: track), duration: duration, position: positionOverride ?? exactPosition, rate: rate,
            status: playing ? .playing : .paused, canPrevious: true, canNext: queue.canGoNext, spoken: track.playbackKind != .music))
    }
    /// The cover file of a song of the queue.
    public func cover(of song: TrackRow) -> URL? {
        song.artworkKey.flatMap { covers[song.id]?.appendingPathComponent($0 + ".jpg", isDirectory: false) }
    }
    private func add(_ songs: [TrackRow], covers folder: URL?) {
        for song in songs { rows[song.id] = song; covers[song.id] = folder }
    }
    private func refreshQueue() {
        queueRows = queue.currentAndUpcoming.compactMap { rows[$0] }
        queueRevision += 1
    }
    /// The one way to change the queue outside a track load: the visible rows and the media
    /// session always follow, so no caller can forget either.
    private func mutateQueue(_ change: (inout PlaybackQueue) -> Void) {
        change(&queue); refreshQueue(); publishSession(); schedulePreloadNext()
    }
    /// Adds songs to the queue, or plays them when it is empty. `covers` is the folder of their covers.
    public func enqueue(_ incoming: [TrackRow], covers: URL?, next: Bool = false, at insertion: Int? = nil) {
        let valid = incoming.filter { $0.path != nil }
        guard let first = valid.first else { return }
        if track == nil { return start(first, in: valid, covers: covers) }
        host.didEnqueue(valid)
        add(valid, covers: covers)
        let ids = valid.map(\.id)
        mutateQueue { queue in
            if let insertion { queue.insert(ids, at: insertion) }
            else if next { queue.insert(ids, at: 0) }
            else { queue.append(ids) }
        }
    }
    /// Adds songs dropped on the queue. False when none of them can be played.
    public func enqueue(ids: [String], at insertion: Int) -> Bool {
        let (songs, covers) = host.songs(ids)
        enqueue(songs, covers: covers, at: insertion)
        return !songs.isEmpty
    }
    public func jump(to id: String) { guard queue.jump(to: id), let row = rows[id] else { return }; load(row) }
    public func removeFromQueue(_ ids: Set<String>) { mutateQueue { $0.remove(ids) } }
    public func moveInQueue(_ ids: [String], to index: Int) { mutateQueue { $0.move(ids, to: index) } }
    public func moveInQueue(_ id: String, to index: Int) { moveInQueue([id], to: index) }
    public func clearUpcoming() { mutateQueue { $0.clearUpcoming() } }
    public func setRepeat(_ mode: PlaybackQueue.RepeatMode) { repeatMode = mode; queue.repeatMode = mode; publishSession(); schedulePreloadNext() }
    public func setRate(_ value: Double) {
        guard let track, PlaybackRules.canSetRate(value, spoken: track.playbackKind != .music) else { return }
        clock.setRate(value, at: now, enginePosition: engineStorage?.currentPosition); publishClock()
        spokenRates[track.playbackKind] = value; engineStorage?.setRate(value); publishSession()
    }
    private func configure(_ engine: AudioEngine) {
        engineStorage = engine
        engine.onProgress = { [weak self] position, duration in
            guard let self, self.track != nil else { return }
            let durationKnown = self.clock.progress(position: position, duration: duration, at: self.now)
            self.publishClock()
            if durationKnown { self.publishSession() }
        }
        engine.onPlaybackState = { [weak self] playing in
            guard let self, !self.replacingTrack, self.track != nil, self.playing != playing else { return }
            self.clock.setPlaying(playing, at: self.now, enginePosition: self.engineStorage?.currentPosition)
            self.publishClock(); self.publishSession()
        }
        engine.onEnd = { [weak self] in self?.next(automatic: true) }
        engine.onError = { [weak self] message in
            guard let self else { return }
            self.engine.stop(); self.clock.stop(); self.publishClock(); self.error = message; self.publishSession()
        }
        engine.setVolume(volume)
    }
    /// Plays a song, then the ones shown after it. `covers` is the folder of their covers.
    public func start(_ track: TrackRow, in displayed: [TrackRow], covers: URL?) {
        host.didReset(); host.didEnqueue(displayed)
        rows = [:]; self.covers = [:]
        add(displayed.filter { $0.path != nil }, covers: covers)
        guard rows[track.id] != nil else { return }
        queue.start(ids: displayed.filter { $0.path != nil }.map(\.id), at: track.id)
        load(track)
    }

    public func refreshMetadata(_ updated: [TrackRow]) {
        let byID = Dictionary(updated.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        for (id, row) in byID where rows[id] != nil {
            rows[id] = row
        }
        if let current = track, let updatedCurrent = byID[current.id] {
            track = updatedCurrent
            publishSession()
        }
    }
    private func load(_ row: TrackRow) {
        guard let path = row.path else { return }
        replacingTrack = true
        defer { replacingTrack = false }
        generation += 1
        let revision = generation
        analysis?.cancel()
        engine.stop()
        clock.load(rate: row.playbackKind == .music ? 1 : (spokenRates[row.playbackKind] ?? 1), at: now)
        track = row; error = ""; samples = []; publishClock()
        refreshQueue()
        host.presenceChanged(true)
        engine.load(URL(fileURLWithPath: path))
        guard error.isEmpty else { return }
        engine.setVolume(volume)
        engine.setRate(rate); engine.play(); publishSession()
        schedulePreloadNext()
        analysis = Task { [weak self] in
            #if os(macOS)
            let result = await AudioAnalysis.read(URL(fileURLWithPath: path), onSpectrum: { [weak self] spectrum in
                Task { @MainActor [weak self] in
                    guard let self, self.generation == revision else { return }
                    self.host.didAnalyze(spectrum, row.id)
                }
            })
            guard !Task.isCancelled, let self, revision == self.generation else { return }
            self.samples = result.samples
            if let spectrum = result.spectrum { self.host.didAnalyze(spectrum, row.id) }
            #else
            let peaks = await AudioWaveform.samples(URL(fileURLWithPath: path))
            guard !Task.isCancelled, let self, revision == self.generation else { return }
            self.samples = peaks
            #endif
        }
    }
    public func toggle() {
        guard track != nil else { return }
        if !error.isEmpty, let track { load(track); return }
        if !playing, clock.atEnd { seek(0) }
        setPlaying(!playing)
    }
    public func setPlaying(_ value: Bool) {
        guard track != nil else { return }
        if value && !error.isEmpty, let track { load(track); return }
        guard playing != value else { return }
        clock.setPlaying(value, at: now, enginePosition: engineStorage?.currentPosition); publishClock()
        if playing { engine.play() } else { engine.pause() }
        publishSession()
    }
    public func next(automatic: Bool = false) {
        guard let id = queue.next(automatic: automatic), let row = rows[id] else {
            #if os(macOS)
            close()
            #else
            engine.pause()
            if automatic { clock.finish() } else { clock.stop() }
            publishClock()
            #endif
            return
        }
        load(row)
    }
    public func previous() {
        if PlaybackRules.previousRestarts(position: exactPosition) { seek(0); return }
        if let id = queue.previous(), let row = rows[id] { load(row) }
    }
    public func seek(_ seconds: Double) {
        guard seconds.isFinite, track != nil else { return }
        let value = clock.beginSeek(to: seconds, at: now); publishClock()
        let revision = generation
        publishSession(positionOverride: value)
        engine.seek(value) { [weak self] in
            guard let self, self.generation == revision, self.clock.completeSeek(value, at: self.now) else { return }
            self.publishClock(); self.publishSession(positionOverride: value)
        }
    }
    public func setVolume(_ value: Double) {
        guard value.isFinite else { return }
        volume = min(1, max(0, value))
        if volume > 0 { unmutedVolume = volume }
        engineStorage?.setVolume(volume)
    }
    public func toggleMute() { setVolume(volume > 0 ? 0 : unmutedVolume) }
    public func toggleShuffle() { shuffled.toggle(); let on = shuffled; mutateQueue { $0.setShuffled(on) } }
    public func cycleRepeat() {
        repeatMode = PlaybackQueue.RepeatMode(rawValue: (repeatMode.rawValue + 1) % 3)!
        queue.repeatMode = repeatMode; publishSession()
    }
    public func setVisible(_ visible: Bool) { self.visible = visible; engineStorage?.setVisible(visible) }
    public func removeTracks(ids removed: Set<String>) {
        guard !removed.isEmpty else { return }
        for id in removed { rows[id] = nil; covers[id] = nil }
        let removedCurrent = track.map { removed.contains($0.id) } ?? false
        queue.remove(ids: removed)
        if removedCurrent {
            if let nextID = queue.current, let nextRow = rows[nextID] {
                load(nextRow)
                return
            } else {
                close()
                return
            }
        }
        mutateQueue { _ in }
    }
    /// Also lets controlled checks wait for the current derived data without stopping playback.
    public func waitForAnalysis() async { await analysis?.value }

    public func prepareForExit() async {
        let pending = analysis; close(); await pending?.value
    }
    private func schedulePreloadNext() {
        guard let engineStorage else { return }
        let nextID = queue.upcoming.first ?? (queue.repeatMode == .all ? queue.ids.first : nil)
        guard let nextID, nextID != track?.id, let nextPath = rows[nextID]?.path else {
            engineStorage.preloadNext(nil)
            return
        }
        engineStorage.preloadNext(URL(fileURLWithPath: nextPath))
    }

    public func close() {
        host.didReset()
        clock.reset()
        generation += 1; analysis?.cancel(); analysis = nil
        engineStorage?.preloadNext(nil)
        engineStorage?.stop(); engineStorage = nil; queue.clear(); rows = [:]; covers = [:]
        track = nil; samples = []; publishClock(); error = ""
        refreshQueue(); publishSession()
        host.presenceChanged(false)
    }
}
