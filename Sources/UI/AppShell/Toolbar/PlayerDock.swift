import AppLogic
import Foundation
import SwiftCrossUI
#if canImport(AppKitBackend)
    import AppKit
    import AppKitBackend
    import AppKit
    import AppKitBackend
#endif

/// Kept separate from ContentView so playback updates never change its library inputs.
struct PlayerDock: View {
    #if canImport(AppKitBackend)
    var body: some View { EmptyView() }
    #else
    @State private var watched = Watched(PlaybackController.shared, \.didChange)
    private var player: PlaybackController { watched.value }
    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 16) {
                if let track = player.track {
                    if let key = track.artworkKey, let folder = PlaybackController.shared.artworkFolder {
                        Thumbnail(url: folder.appendingPathComponent(key + ".jpg"), pixels: 112)
                            .frame(width: 56, height: 56).cornerRadius(9)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(track.title).font(.system(size: 15, weight: .semibold))
                        Text(track.artist).font(.system(size: 12)).foregroundColor(.gray)
                    }.frame(width: 210)
                }
                Spacer()
                PlayerButton(symbol: "shuffle", label: "Shuffle", active: player.shuffled) { player.toggleShuffle() }
                PlayerButton(symbol: "backward.end.fill", label: "Previous") { player.previous() }
                PlayerButton(symbol: player.playing ? "pause.fill" : "play.fill", label: player.playing ? "Pause" : "Play") { player.toggle() }
                PlayerButton(symbol: "forward.end.fill", label: "Next") { player.next() }
                PlayerButton(symbol: player.repeatMode == .one ? "repeat.1" : "repeat", label: "Repeat", active: player.repeatMode != .off) { player.cycleRepeat() }
                Spacer()
                Symbol(name: "speaker.wave.2.fill", size: 20, pointSize: 17, tint: .secondary)
                Slider(value: Binding(get: { player.volume }, set: { player.setVolume($0) }), in: 0.0...1.0).frame(width: 80)
                PlayerButton(symbol: "xmark", label: "Close") { player.close() }
            }
            WaveformShape(samples: player.samples).fill(Color.blue.opacity(0.7)).frame(height: 24)
            Slider(value: Binding(get: { player.position }, set: { player.seek($0) }), in: 0.0...max(1, player.duration))
            if !player.error.isEmpty { Text(player.error).foregroundColor(.red) }
        }.padding(16).background(GlassSurface(floating: true)).cornerRadius(22).padding(12)
    }
    #endif
}

struct PlayerButton: View {
    var symbol: String
    var label: String
    var active = false
    var action: @MainActor @Sendable () -> Void
    var body: some View {
        Button(action: action) {
            Symbol(name: symbol, size: 26, pointSize: 22, tint: active ? .accent : .primary)
        }.buttonStyle(.plain).frame(width: 34, height: 36).help(label)
    }
}

struct WaveformShape: Shape {
    var samples: [Float]
    nonisolated func path(in bounds: Path.Rect) -> Path {
        var path = Path()
        let count = max(1, min(128, Int(bounds.width / 4)))
        for i in 0..<count {
            let sample = samples.isEmpty ? 0.05 : Double(samples[min(samples.count - 1, i * samples.count / count)])
            let h = max(2, min(bounds.height, sample * bounds.height))
            path = path.addRectangle(.init(x: bounds.x + Double(i) * bounds.width / Double(count),
                                          y: bounds.y + (bounds.height - h) / 2, width: 2, height: h))
        }
        return path
    }
}
