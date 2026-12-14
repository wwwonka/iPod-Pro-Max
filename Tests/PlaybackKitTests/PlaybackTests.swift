#if os(macOS)
import Foundation
import Testing
@testable import PlaybackKit

@MainActor private final class SilentEngine: AudioEngine {
    var onProgress: ((Double, Double) -> Void)?
    var onEnd: (() -> Void)?
    var onError: ((String) -> Void)?
    func load(_ url: URL) {}
    func play() {}
    func pause() {}
    func seek(_ seconds: Double) {}
    func setVolume(_ volume: Double) {}
    func setVisible(_ visible: Bool) {}
    func stop() {}
}

@Suite @MainActor struct PlaybackTests {
    /// Asked through the protocol, as the toolbar does each time a track starts.
    @Test func nativeEngineGivesItsPlayerToTheRoutePicker() {
        let engine = Playback.makeEngine()
        #expect(engine.routePlayer != nil)
        #expect(engine.isProgressObserverInstalled != nil)
        engine.stop()
    }
    @Test func engineWithoutNativePlayerHasNoRoute() {
        let engine: any AudioEngine = SilentEngine()
        #expect(engine.routePlayer == nil)
        #expect(engine.isProgressObserverInstalled == nil)
    }
}
#endif
