import Foundation
#if os(macOS)
import AVFoundation
#endif

@MainActor public protocol AudioEngine: AnyObject {
    var onProgress: ((Double, Double) -> Void)? { get set }
    var onEnd: (() -> Void)? { get set }
    var onError: ((String) -> Void)? { get set }
    func load(_ url: URL)
    func play()
    func pause()
    func seek(_ seconds: Double)
    func seek(_ seconds: Double, completion: @escaping () -> Void)
    func setVolume(_ volume: Double)
    func setVisible(_ visible: Bool)
    func stop()
    func setRate(_ rate: Double)
    var currentPosition: Double? { get }
    var onPlaybackState: ((Bool) -> Void)? { get set }
    func preloadNext(_ url: URL?)
    #if os(macOS)
    /// The player to connect to the system's AirPlay picker, if the engine has one.
    var routePlayer: AVPlayer? { get }
    /// Whether progress is being delivered; nil when the engine can't tell. Verifies that a hidden
    /// player does no work.
    var isProgressObserverInstalled: Bool? { get }
    #endif
}
public extension AudioEngine {
    #if os(macOS)
    var routePlayer: AVPlayer? { nil }
    var isProgressObserverInstalled: Bool? { nil }
    #endif
    func seek(_ seconds: Double, completion: @escaping () -> Void) { seek(seconds); completion() }
    func setRate(_ rate: Double) {}
    var currentPosition: Double? { nil }
    var onPlaybackState: ((Bool) -> Void)? { get { nil } set {} }
    func preloadNext(_ url: URL?) {}
}

