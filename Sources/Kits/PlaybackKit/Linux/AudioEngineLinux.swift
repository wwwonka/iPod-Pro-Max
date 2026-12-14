import Foundation

#if os(Linux)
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
