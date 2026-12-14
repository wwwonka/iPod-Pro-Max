import Foundation

#if os(Windows)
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
#endif
