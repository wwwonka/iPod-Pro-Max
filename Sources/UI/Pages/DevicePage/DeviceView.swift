import AppLogic
import Foundation
import iPodKit
import LibraryKit
import SwiftCrossUI

/// The iPod page: tabs, then the summary or the open tab's list. `DevicePage` decides what they say and do.
struct DeviceView: View {
    @State private var watched: Watched<DevicePage>
    /// Plays a song of the list, then the ones after it, with the iPod's own covers.
    var onPlay: (TrackRow, [TrackRow], URL?) -> Void
    private var page: DevicePage { watched.value }

    init(page: DevicePage, onPlay: @escaping (TrackRow, [TrackRow], URL?) -> Void) {
        _watched = State(wrappedValue: Watched(page, \.didChange))
        self.onPlay = onPlay
    }

    /// The height of the tab strip under the toolbar.
    static let tabStrip = 44
    /// Room between the tabs and the tab's content.
    static let contentGap = 15
    /// Any name makes the table offer to remove its songs.
    private static let listID = "ipod"

    var body: some View {
        Group {
            #if canImport(AppKitBackend)
            switch page.tab {
            case .summary:
                // The page scrolls under its tabs, which read as part of the toolbar.
                NativePage(spec: page.summary, topInset: titleBarHeight + Double(Self.tabStrip) + Double(Self.contentGap) + 12,
                           reflectionBand: Double(Self.tabStrip), onEvent: handle)
                    .overlay(alignment: .top) { tabBar }
            case .photos:
                VStack(spacing: 0) {
                    tabBar
                    DevicePhotoGrid(device: page.device, revision: page.revision).padding(.top, Self.contentGap)
                }
            default:
                VStack(spacing: 0) { tabBar; list.padding(.top, Self.contentGap) }
            }
            #else
            VStack(spacing: 0) {
                tabBar
                if page.tab == .summary { PlainPage(spec: page.summary, name: page.nameEdit, onEditName: editName, onEvent: handle) } else { list }
            }
            #endif
        }
        .disabled(page.nameEdit.isSaving)
    }

    private func handle(_ event: PageEvent) {
        if event == .pressed("reveal") { showInFileManager(page.device.mountPoint) } else { page.handle(event) }
    }

    private func editName(_ editing: Bool) {
        if editing { page.editName() } else { page.cancelNameEdit() }
    }

    private var tabBar: some View {
        #if canImport(AppKitBackend)
        DeviceTabStrip(titles: DevicePage.Tab.allCases.map(\.rawValue), selected: DevicePage.Tab.allCases.firstIndex(of: page.tab) ?? 0,
                       onSelect: { page.tab = DevicePage.Tab.allCases[$0] })
            .frame(height: Self.tabStrip)
            .padding(.top, Int(titleBarHeight))
        #else
        HStack(spacing: 4) {
            Spacer()
            ForEach(DevicePage.Tab.allCases, id: \.self) { item in
                Button(item.rawValue) { page.tab = item }
                    .buttonStyle(.borderless)
                    .font(.system(size: 13, weight: page.tab == item ? .bold : .regular))
                    .foregroundColor(page.tab == item ? MacColor.accent : MacColor.secondaryText)
                    .padding(.horizontal, 10)
            }
            Spacer()
        }
        .padding(.vertical, 6)
        #endif
    }

    /// Every song, episode, chapter or video on the iPod in one list. Delete (or the row menu)
    /// removes the selection from the iPod; songs can also be played and imported.
    @ViewBuilder
    private var list: some View {
        if let rows = page.rows {
            let isMusic = page.tab == .music
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    Text(page.rowCount).font(.system(size: 11)).foregroundColor(MacColor.secondaryText)
                    if isMusic {
                        Spacer()
                        Toggle("Only songs not in this library", isOn: Binding(get: { page.onlyNotInLibrary }, set: { page.onlyNotInLibrary = $0 }))
                        Button("Import Selected…") { page.importSongs() }.disabled(page.selection.isEmpty || !page.canImport)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 6)
                TrackTable(rows: rows, isActive: true,
                           onPlay: { if isMusic { onPlay($0, $1, page.artworkFolder) } },
                           artworkFolder: isMusic ? page.artworkFolder : nil,
                           currentPlaylistID: page.canDelete ? Self.listID : nil,
                           onRemoveFromPlaylist: { ids, _ in page.delete(ids) },
                           onSelectionChange: { if isMusic { page.selection = $0 } },
                           viewKey: page.listKey, sortScope: page.listKey, listKind: .ipod,
                           removeTitle: "Delete from iPod")
            }
        } else {
            VStack { Spacer(); Text("Reading the iPod…").foregroundColor(MacColor.secondaryText); Spacer() }
                .frame(maxWidth: .infinity)
        }
    }
}
