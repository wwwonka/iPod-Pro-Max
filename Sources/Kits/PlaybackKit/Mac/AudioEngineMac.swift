import Foundation

#if os(macOS)
import AVFoundation
import AppKit

@MainActor public final class PlatformAudioEngine: AudioEngine {
    public var onProgress: ((Double, Double) -> Void)?
    public var onEnd: (() -> Void)?
    public var onError: ((String) -> Void)?
    public var onPlaybackState: ((Bool) -> Void)?
    private var playbackRate: Float = 1
    public var currentPosition: Double? { player.currentTime().seconds }
    private var rateObserver: NSKeyValueObservation?
    private let player = AVPlayer()
    public var routePlayer: AVPlayer { player }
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
    public var isProgressObserverInstalled: Bool { timeObserver != nil }
    public init() {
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
    public func preloadNext(_ url: URL?) {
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
    public func load(_ url: URL) {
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
    public func play() { awaitingPlayback = true; active = true; player.playImmediately(atRate: playbackRate); updateObserver() }
    public func setRate(_ rate: Double) { playbackRate = Float(rate); player.currentItem?.audioTimePitchAlgorithm = .timeDomain; if active { player.rate = playbackRate } }
    public func pause() { awaitingPlayback = false; active = false; player.pause(); updateObserver() }
    public func seek(_ seconds: Double) { seek(seconds, completion: {}) }
    public func seek(_ seconds: Double, completion: @escaping () -> Void) {
        let revision = generation
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor in guard finished, self?.generation == revision else { return }; completion() }
        }
    }
    public func setVolume(_ volume: Double) { player.volume = Float(volume) }
    public func setVisible(_ visible: Bool) { guard self.visible != visible else { return }; self.visible = visible; updateObserver() }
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
    public func stop() {
        generation += 1; pause(); statusObserver = nil
        if let token = endObserver { NotificationCenter.default.removeObserver(token); endObserver = nil }
        player.replaceCurrentItem(with: nil)
        if let activeLocal = activePreloadedFile {
            try? FileManager.default.removeItem(at: activeLocal)
            activePreloadedFile = nil
        }
    }
}
#endif
