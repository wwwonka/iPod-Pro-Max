import Foundation

/// Native playback and system media controls, without exposing platform implementations.
@MainActor public enum Playback {
    public static func makeEngine() -> any AudioEngine { PlatformAudioEngine() }

    public static func makeMediaSession() -> any MediaSession {
        #if os(macOS)
        return MacMediaSession()
        #else
        return SimulatedMediaSession()
        #endif
    }
}
