import PlaybackKit
import Foundation
import MediaKit
import MetadataKit
import iPodKit
import LibraryKit

/// Portable presentation state. No drawing, network calls or repeating deadlines.
@MainActor public final class PlayerDisplayController {
    public static let shared = PlayerDisplayController()
    public private(set) var mode: PlayerLCDMode = .title
    public private(set) var showsRemaining = true
    public private(set) var lyrics: [TimedLyric] = []
    public private(set) var chapters: [PlaybackChapter] = []
    public private(set) var spectrum: PlayerSpectrum?
    public func setSpectrum(_ value: PlayerSpectrum, forTrackID id: String) {
        guard trackID == id, value.frames.count >= (spectrum?.frames.count ?? 0) else { return }
        spectrum = value; didChange.send()
    }
    public private(set) var lyricIndex: Int?
    public var idleDetail = "" { didSet { if idleDetail != oldValue { didChange.send() } } }
    /// Each LCD keeps its own cancellable subscription; probes cannot replace a live view.
    public let didChange = ChangeSignal()
    public var onReveal: ((String) -> Void)?
    private var sources: [String: (String) -> Void] = [:]
    public func clearSources() { sources.removeAll(); onReveal = nil }
    public func registerSource(_ ids: [String], action: @escaping (String) -> Void) {
        for id in ids { sources[id] = action }
        onReveal = { [weak self] id in self?.sources[id]?(id) }
    }
    public var onFavorite: ((String, Bool) -> Void)?
    public var favoriteValue: (String) -> Bool? = { _ in nil }
    public var canReveal: (String) -> Bool = { _ in false }
    private var store: PortableLibraryStore?
    private var trackID: String?
    private var detailsTask: Task<Void, Never>?
    private var lyricDeadline: Task<Void, Never>?
    private var lyricDue: Double?
    private var playbackToken: ChangeObservation?
    private var activityToken: ChangeObservation?
    private var lastPosition = 0.0
    private var lastRate = 1.0
    private(set) var jumpedLastRefresh = false
    private var visible = true
    private var idleDeviceID: String?
    private var idleDevice: IPodDevice?
    private var idleGeneration = 0
    private var idleTask: Task<Void, Never>?
    private let readFreeSpace: @Sendable (IPodDevice) -> Int64
    public func setIdleDevices(_ devices: [IPodDevice], selectedID: String?) {
        setIdleDevice(devices.first { $0.id == (selectedID ?? idleDeviceID) } ?? devices.first)
    }
    private func setIdleDevice(_ device: IPodDevice?) {
        idleDevice = device
        guard idleDeviceID != device?.id else { return }
        idleDeviceID = device?.id; idleTask?.cancel()
        idleDetail = ""
        refreshIdleSpace()
    }
    public func invalidateIdleSpace(for deviceID: String) {
        guard idleDeviceID == deviceID else { return }
        refreshIdleSpace()
    }
    private func refreshIdleSpace() {
        idleGeneration += 1
        let generation = idleGeneration
        idleTask?.cancel()
        guard let device = idleDevice else { return }
        idleTask = Task { [weak self] in
            let reader = self?.readFreeSpace
            let free = await Task.detached(priority: .utility) { reader?(device) ?? 0 }.value
            guard !Task.isCancelled, let self, self.idleDeviceID == device.id, self.idleGeneration == generation else { return }
            self.idleDetail = ByteCountFormatter.string(fromByteCount: free, countStyle: .file) + " free"
        }
    }
    public init(readFreeSpace: @escaping @Sendable (IPodDevice) -> Int64 = { $0.volumeStats().free }) {
        self.readFreeSpace = readFreeSpace
        playbackToken = PlaybackController.shared.didChange.observe { [weak self] in self?.refresh() }
        activityToken = PlayerActivityController.shared.didChange.observe { [weak self] in self?.didChange.send() }
    }
    deinit { detailsTask?.cancel(); lyricDeadline?.cancel(); idleTask?.cancel() }
    public func waitForIdleSpace() async { await idleTask?.value }
    public var resolvedMode: PlayerLCDMode { mode.resolved(hasLyrics: !lyrics.isEmpty) }
    func load(_ settings: PortableSettings?, store: PortableLibraryStore) {
        self.store = store
        mode = PlayerLCDMode(rawValue: settings?.playerLCDMode ?? "title") ?? .title
        showsRemaining = settings?.playerShowsRemaining ?? true
        didChange.send()
    }
    public func choose(_ mode: PlayerLCDMode) { self.mode = mode; persist(); refresh() }
    public func cycle() { guard PlaybackController.shared.track != nil else { return }; choose(mode.next(hasLyrics: !lyrics.isEmpty)) }
    public func toggleTime() { showsRemaining.toggle(); persist(); didChange.send() }
    private func persist() {
        guard let store else { return }
        PortablePreferences.shared.change(in: store) { [mode, showsRemaining] in
            $0.playerLCDMode = mode.rawValue
            $0.playerShowsRemaining = showsRemaining
        }
    }
    public func setVisible(_ value: Bool) { guard visible != value else { return }; visible = value; refresh() }
    func refresh() {
        let playback = PlaybackController.shared
        if trackID != playback.track?.id {
            trackID = playback.track?.id; lyrics = []; chapters = []; lyricIndex = nil; spectrum = nil
            detailsTask?.cancel(); lyricDeadline?.cancel(); lyricDue = nil
            if let track = playback.track {
                let id = track.id
                let hostFolder = store?.hostFolder.url
                let worker = Task.detached(priority: .utility) { () -> ([TimedLyric], [PlaybackChapter]) in
                    var lines = SynchronizedLyrics.parse(track.lyrics)
                    if lines.isEmpty, let hostFolder {
                        let key = track.audioFingerprint ?? id
                        if let lrc = LyricsStorage.readLRC(fingerprint: key, hostFolder: hostFolder) {
                            lines = SynchronizedLyrics.parse(lrc)
                        }
                    }
                    var chapters: [PlaybackChapter] = []
                    #if os(macOS)
                    if let path = track.path {
                        let details = PlaybackDetails.read(URL(fileURLWithPath: path), needsLyrics: lines.isEmpty)
                        if lines.isEmpty { lines = SynchronizedLyrics.parse(details.lyrics) }
                        chapters = details.chapters
                    }
                    #endif
                    return (lines, chapters)
                }
                detailsTask = Task { [weak self] in
                    let result = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
                    guard !Task.isCancelled, let self, self.trackID == id else { return }
                    self.lyrics = result.0; self.chapters = result.1; self.refresh()
                }
            }
        }
        lyricIndex = SynchronizedLyrics.index(at: playback.position, in: lyrics)
        let next = (lyricIndex.map { $0 + 1 } ?? 0)
        let due = next < lyrics.count ? lyrics[next].time : nil
        let jumped = abs(playback.position - lastPosition) > 1
        jumpedLastRefresh = jumped
        lastPosition = playback.position
        let rateChanged = lastRate != playback.rate; lastRate = playback.rate
        if rateChanged || due != lyricDue || !playback.playing || !visible || resolvedMode != .lyrics || jumped {
            lyricDeadline?.cancel(); lyricDeadline = nil; lyricDue = nil
            if playback.playing, visible, resolvedMode == .lyrics, let due {
                lyricDue = due
                let delay = max(0.001, (due - playback.position) / playback.rate)
                lyricDeadline = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(min(delay, 86400) * 1_000_000_000))
                    guard !Task.isCancelled, let self else { return }
                    self.lyricIndex = next
                    self.lyricDue = nil
                    self.didChange.send()
                    // The next engine position event schedules the following line.
                }
            }
        }
        didChange.send()
    }
}
