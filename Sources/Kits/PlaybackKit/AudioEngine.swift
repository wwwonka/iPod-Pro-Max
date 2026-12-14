import Foundation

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
}
public extension AudioEngine {
    func seek(_ seconds: Double, completion: @escaping () -> Void) { seek(seconds); completion() }
    func setRate(_ rate: Double) {}
    var currentPosition: Double? { nil }
    var onPlaybackState: ((Bool) -> Void)? { get { nil } set {} }
    func preloadNext(_ url: URL?) {}
}

