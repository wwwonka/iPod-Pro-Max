#if os(macOS)
import AVFoundation

public extension AudioEngine {
    /// Connect the native route picker to this engine's player, if it has one.
    var routePlayer: AVPlayer? { (self as? PlatformAudioEngine)?.routePlayer }

    /// Whether native progress delivery is active; used to verify visibility-driven suspension.
    var isProgressObserverInstalled: Bool? { (self as? PlatformAudioEngine)?.isProgressObserverInstalled }
}
#endif
