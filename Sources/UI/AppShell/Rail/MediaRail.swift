import AppLogic
import Foundation
import SwiftCrossUI

#if canImport(AppKitBackend)
import AppKit
import AppKitBackend

struct MediaRail: NSViewRepresentable {
    @Binding var selection: SidebarItem
    var devices: [String]
    var animateDeviceChanges = true
    /// Each connected iPod's volume, for "Reveal in Finder".
    var mountPoints: [String: URL] = [:]
    var onEject: (String) -> Void = { _ in }
    func makeNSView(context: Context) -> MediaRailView { MediaRailView() }
    func updateNSView(_ view: MediaRailView, context: Context) {
        view.animateDeviceChanges = animateDeviceChanges
        view.devices = devices
        view.mountPoints = mountPoints
        view.onEject = onEject
        view.onSelect = { selection = $0 }
        view.show(selection)
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MediaRailView, context: Context) -> ViewSize {
        ViewSize(mediaRailWidth, proposal.height ?? 600)
    }
}

/// Draws nothing itself: the rail sits straight on the window's glass.
/// The rail's measures, in points.
enum MediaRailMetrics {
    static let button = 36.0
    /// From one button's top to the next.
    static let pitch = 44.0
    static let symbolSize = 17.0
    /// The music note is optically taller than the other symbols at the same point size.
    static let musicSymbolSize = 15.5
    /// The custom outline has a squarer canvas than SF Symbols and reads larger at equal size.
    static let podcastsSymbolSize = 15.0
    /// Photos and Games read a little smaller than the other glyphs at an equal point size.
    static let wideSymbolSize = 17.5
    /// The widest a glyph may be drawn: what the podcasts glyph measures at `symbolSize`.
    static let glyphMaxWidth = 21.0
    static let wideGlyphMaxWidth = 22.0
    /// Matches the tighter rounding of a native toolbar item's hover plate.
    static let cornerRadius = 8.0
    static let topGap = 8.0
    static let bottomGap = 12.0
    /// Floating labels and the extras menu overlap the rail by the same amount.
    static let floatingPanelOffset = 2.0
    /// Extra room under the iPod button for the separator line.
    static let separatorExtra = 12.0
    /// Distance from the window's top to the divider below the connected iPod.
    static let deviceDividerTop = titleBarHeight + topGap + button + (pitch - button + separatorExtra) / 2
}
#endif

#if !canImport(AppKitBackend)
struct MediaRail: View {
    @Binding var selection: SidebarItem
    var devices: [String]
    var animateDeviceChanges = true
    var body: some View {
        VStack(spacing: 14) {
            Spacer().frame(height: titleBarHeight + 6)
            Button(action: { if let id = devices.first { selection = .device(id) } }) {
                Symbol(name: "ipod", size: 32, pointSize: 25, tint: .primary)
            }.buttonStyle(.plain).frame(width: 46, height: 46).help("Connected iPods")
            ForEach(SidebarItem.library, id: \.self) { item in
                Button(action: { selection = item }) {
                    Symbol(name: item.icon, size: 32, pointSize: 25, tint: isSelected(item) ? .primary : .secondary)
                }
                .buttonStyle(.plain).help(item.title)
                .frame(width: 46, height: 46)
                .background(isSelected(item) ? Color.blue.opacity(0.28) : Color.clear)
                .cornerRadius(12)
                .titleBarControl()
            }
            Spacer()
        }
        .frame(width: 68)
        .background(GlassSurface())
    }
    private func isSelected(_ item: SidebarItem) -> Bool {
        selection.media == item
    }
}
#endif

#if canImport(AppKitBackend)
@MainActor
final class MediaRailDropBridge {
    static let shared = MediaRailDropBridge()
    weak var railView: MediaRailView?

    func deviceAt(windowPoint: NSPoint) -> String? {
        railView?.deviceHitAtWindowPoint(windowPoint)
    }

    func setHighlighted(_ highlighted: Bool) {
        railView?.setExternalDropActive(highlighted)
    }
}
#endif
