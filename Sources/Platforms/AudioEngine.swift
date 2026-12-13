import Foundation

#if os(macOS)
import AVFoundation
import AppKit

@MainActor final class PlatformAudioEngine: AudioEngine {
    var onProgress: ((Double, Double) -> Void)?
    var onEnd: (() -> Void)?
    var onError: ((String) -> Void)?
    var onPlaybackState: ((Bool) -> Void)?
    private var playbackRate: Float = 1
    var currentPosition: Double? { player.currentTime().seconds }
    private var rateObserver: NSKeyValueObservation?
    private let player = AVPlayer()
    var routePlayer: AVPlayer { player }
    private var timeObserver: Any?
    private var statusObserver: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var visible = true
    private var awaitingPlayback = false
    private var active = false
    private var generation = 0
    private var preloadTask: Task<Void, Never>?
    private var preloadedNext: (source: URL, localFile: URL, asset: AVURLAsset)?
    private var activePreloadedFile: URL?
    /// The LCD owns visibility. Auxiliary windows must never reactivate this clock.
    var isProgressObserverInstalled: Bool { timeObserver != nil }
    init() {
        rateObserver = player.observe(\.rate, options: [.new]) { [weak self] player, _ in
            let item = player.currentItem
            Task { @MainActor [weak self] in
                guard let self, item != nil, self.player.currentItem === item else { return }
                let rate = self.player.rate
                if rate == 0, self.active, !self.awaitingPlayback, self.player.timeControlStatus == .paused {
                    self.active = false; self.updateObserver(); self.onPlaybackState?(false)
                } else if rate > 0 {
                    if !self.active { self.active = true; self.updateObserver(); self.onPlaybackState?(true) }
                }
            }
        }

    }
    deinit {
        if let token = timeObserver { player.removeTimeObserver(token) }
        if let token = endObserver { NotificationCenter.default.removeObserver(token) }
        preloadTask?.cancel()
        if let local = preloadedNext?.localFile { try? FileManager.default.removeItem(at: local) }
        if let activeLocal = activePreloadedFile { try? FileManager.default.removeItem(at: activeLocal) }
        let player = player
        Task { @MainActor in player.pause() }
    }
    func preloadNext(_ url: URL?) {
        if let url, preloadedNext?.source == url { return }
        preloadTask?.cancel()
        preloadTask = nil
        if let existing = preloadedNext?.localFile, existing != activePreloadedFile {
            try? FileManager.default.removeItem(at: existing)
        }
        preloadedNext = nil
        guard let url else { return }
        let shouldCacheLocally = url.path.contains("/iPod_Control/")
            || ((try? url.resourceValues(forKeys: [.volumeIsInternalKey]).volumeIsInternal) == false)
        guard shouldCacheLocally else { return }
        preloadTask = Task { @MainActor [weak self] in
            let prepared = await Task.detached(priority: .utility) { () -> (URL, AVURLAsset)? in
                guard !Task.isCancelled else { return nil }
                let ext = url.pathExtension.isEmpty ? "audio" : url.pathExtension
                let dest = FileManager.default.temporaryDirectory
                    .appendingPathComponent("ippm-preload-\(UUID().uuidString).\(ext)", isDirectory: false)
                do {
                    try FileManager.default.copyItem(at: url, to: dest)
                    if Task.isCancelled {
                        try? FileManager.default.removeItem(at: dest)
                        return nil
                    }
                    let asset = AVURLAsset(url: dest)
                    if #available(macOS 12, *) {
                        _ = try? await asset.load(.isPlayable, .duration)
                    } else {
                        await withCheckedContinuation { continuation in
                            asset.loadValuesAsynchronously(forKeys: ["playable", "duration"]) {
                                continuation.resume()
                            }
                        }
                    }
                    if Task.isCancelled {
                        try? FileManager.default.removeItem(at: dest)
                        return nil
                    }
                    return (dest, asset)
                } catch {
                    try? FileManager.default.removeItem(at: dest)
                    return nil
                }
            }.value
            guard let prepared else { return }
            guard let self, !Task.isCancelled else {
                try? FileManager.default.removeItem(at: prepared.0)
                return
            }
            if let stale = self.preloadedNext?.localFile, stale != self.activePreloadedFile {
                try? FileManager.default.removeItem(at: stale)
            }
            self.preloadedNext = (source: url, localFile: prepared.0, asset: prepared.1)
        }
    }
    func load(_ url: URL) {
        let matchedPreload = (preloadedNext?.source == url) ? preloadedNext : nil
        if matchedPreload != nil { preloadedNext = nil }
        stop()
        let revision = generation
        let item: AVPlayerItem
        if let matchedPreload, FileManager.default.fileExists(atPath: matchedPreload.localFile.path) {
            activePreloadedFile = matchedPreload.localFile
            item = AVPlayerItem(asset: matchedPreload.asset)
        } else {
            item = AVPlayerItem(url: url)
        }
        statusObserver = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            if item.status == .readyToPlay {
                let duration = item.duration.seconds
                Task { @MainActor [weak self] in
                    guard let self, self.generation == revision else { return }
                    self.onProgress?(self.player.currentTime().seconds, duration)
                }
            }
            if item.status == .failed {
                let message = item.error?.localizedDescription ?? "This audio file couldn't be played."
                Task { @MainActor [weak self] in
                    guard self?.generation == revision else { return }; self?.onError?(message)
                }
            }
        }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if self?.generation == revision { self?.onEnd?() } }
        }
        player.replaceCurrentItem(with: item)
    }
    func play() { awaitingPlayback = true; active = true; player.playImmediately(atRate: playbackRate); updateObserver() }
    func setRate(_ rate: Double) { playbackRate = Float(rate); player.currentItem?.audioTimePitchAlgorithm = .timeDomain; if active { player.rate = playbackRate } }
    func pause() { awaitingPlayback = false; active = false; player.pause(); updateObserver() }
    func seek(_ seconds: Double) { seek(seconds, completion: {}) }
    func seek(_ seconds: Double, completion: @escaping () -> Void) {
        let revision = generation
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor in guard finished, self?.generation == revision else { return }; completion() }
        }
    }
    func setVolume(_ volume: Double) { player.volume = Float(volume) }
    func setVisible(_ visible: Bool) { guard self.visible != visible else { return }; self.visible = visible; updateObserver() }
    private func updateObserver() {
        if (!visible || !active), let token = timeObserver { player.removeTimeObserver(token); timeObserver = nil }
        guard visible, active, timeObserver == nil else { return }
        let revision = generation
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, self.generation == revision else { return }
                if time.seconds > 0, self.player.timeControlStatus == .playing { self.awaitingPlayback = false }
                self.onProgress?(time.seconds, self.player.currentItem?.duration.seconds ?? 0)
            }
        }
    }
    func stop() {
        generation += 1; pause(); statusObserver = nil
        if let token = endObserver { NotificationCenter.default.removeObserver(token); endObserver = nil }
        player.replaceCurrentItem(with: nil)
        if let activeLocal = activePreloadedFile {
            try? FileManager.default.removeItem(at: activeLocal)
            activePreloadedFile = nil
        }
    }
}
#elseif os(Windows)
import UWP
import WindowsFoundation
import WinAppSDK

@MainActor final class PlatformAudioEngine: AudioEngine {
    var onProgress: ((Double, Double) -> Void)?
    var onEnd: (() -> Void)?
    var onError: ((String) -> Void)?
    private var player: UWP.MediaPlayer!
    private var progressTimer: WinAppSDK.DispatcherQueueTimer?
    private var visible = true
    private var active = false
    init() {
        audioTrace("Creating Windows MediaPlayer")
        player = UWP.MediaPlayer()
        audioTrace("Registering Windows media events")
        player.mediaEnded.addHandler { [weak self] _, _ in Task { @MainActor in self?.onEnd?() } }
        player.mediaFailed.addHandler { [weak self] _, args in
            let message = args?.errorMessage ?? "This audio file couldn't be played."
            Task { @MainActor in self?.onError?(message) }
        }
        audioTrace("Registering Windows position events")
        player.playbackSession.positionChanged.addHandler { [weak self] _, _ in
            Task { @MainActor in
                guard let self, self.visible, self.active else { return }
                self.onProgress?(Double(self.player.playbackSession.position.duration) / 10_000_000,
                                 Double(self.player.playbackSession.naturalDuration.duration) / 10_000_000)
            }
        }
    }
    func load(_ url: URL) {
        audioTrace("Loading Windows audio source")
        player.source = MediaSource.createFromUri(Uri(url.absoluteString))
    }
    func play() {
        do { try player.play(); active = true; updateProgressClock() }
        catch { onError?(error.localizedDescription) }
    }
    func pause() { try? player.pause(); active = false; updateProgressClock() }
    func seek(_ seconds: Double) { player.playbackSession.position = TimeSpan(duration: Int64(seconds * 10_000_000)) }
    func setVolume(_ volume: Double) { player.volume = volume }
    func setVisible(_ visible: Bool) { self.visible = visible; updateProgressClock() }
    private func updateProgressClock() {
        try? progressTimer?.stop(); progressTimer = nil
        guard visible, active else { return }
        // WinUI doesn't pump Foundation's timer run loop. Use its native dispatcher clock.
        guard let dispatcher = WinAppSDK.DispatcherQueue.getForCurrentThread(), let timer = try? dispatcher.createTimer() else { return }
        timer.interval = WindowsFoundation.TimeSpan(duration: 2_500_000)
        timer.isRepeating = true
        timer.tick.addHandler { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, self.visible, self.active else { return }
                let session = self.player.playbackSession!
                self.onProgress?(Double(session.position.duration) / 10_000_000, Double(session.naturalDuration.duration) / 10_000_000)
            }
        }
        progressTimer = timer
        try? timer.start()
    }
    func stop() { pause(); player.source = nil }
}
#elseif os(Linux)
import CGStreamerPlayback

@MainActor final class PlatformAudioEngine: AudioEngine {
    var onProgress: ((Double, Double) -> Void)?
    var onEnd: (() -> Void)?
    var onError: ((String) -> Void)?
    private var handle: OpaquePointer?
    private var timer: Timer?
    private var active = false
    private var visible = true
    init() {
        handle = ippm_audio_create({ context, event, message in
            guard let context else { return }
            let owner = Unmanaged<PlatformAudioEngine>.fromOpaque(context).takeUnretainedValue()
            let error = message.map { String(cString: $0) }
            Task { @MainActor [weak owner] in
                if event == 1 { owner?.onEnd?() }
                else if event == 2 { owner?.onError?(error ?? "This audio file couldn't be played.") }
            }
        }, Unmanaged.passUnretained(self).toOpaque())
    }
    func load(_ url: URL) {
        guard let handle else { onError?("GStreamer audio playback is unavailable."); return }
        ippm_audio_load(handle, url.absoluteString)
    }
    func play() { if let handle { ippm_audio_play(handle) }; active = true; updateClock() }
    func pause() { if let handle { ippm_audio_pause(handle) }; active = false; updateClock() }
    func seek(_ seconds: Double) { if let handle { ippm_audio_seek(handle, seconds) } }
    func setVolume(_ volume: Double) { if let handle { ippm_audio_volume(handle, volume) } }
    func setVisible(_ visible: Bool) { self.visible = visible; updateClock() }
    private func updateClock() {
        timer?.invalidate(); timer = nil
        guard visible, active else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let handle = self.handle else { return }
                self.onProgress?(ippm_audio_position(handle), ippm_audio_duration(handle))
            }
        }
    }
    func stop() { pause(); if let handle { ippm_audio_stop(handle) } }
    deinit { timer?.invalidate(); if let handle { ippm_audio_destroy(handle) } }
}
#endif
