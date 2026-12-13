import Foundation
import SwiftCrossUI
import iPodKit
import MediaKit
#if canImport(AppKit)
    import AppKit
#endif

/// The iPod page, copied from the SwiftUI app's `DeviceView`: header, support banner, capacity bar,
/// sync panel, sync options and actions. Read from the iPod itself with iPodKit (name, contents,
/// space). Options are saved on the device. Music can also be browsed, played directly, filtered by
/// library membership, and imported from the Music tab.
struct DeviceView: View {
    var device: IPodDevice
    var library: Library
    var libraryTracks: [LibraryTrack] = []
    var revision: Int = 0
    var isBusy: Bool = false
    var isImporting: Bool = false
    var onEject: () -> Void
    var onSync: (() -> Void)? = nil
    var onRename: (String) -> Void = { _ in }
    var onImportSongs: (([OnDeviceMusicService.OnDeviceTrack]) -> Void)? = nil
    var onPlayTrack: ((TrackRow, [TrackRow], URL?) -> Void)? = nil
    /// The iPod's contents changed outside a sync (songs deleted from the Music tab).
    var onContentsChanged: () -> Void = {}

    /// The page's tabs, as in iTunes: Summary, then one per kind of content on the iPod.
    enum Tab: String, CaseIterable {
        case summary = "Summary", music = "Music", podcasts = "Podcasts", audiobooks = "Audiobooks"
        case videos = "Videos", photos = "Photos"

        /// The tracks a list tab shows; nil for Summary and Photos.
        var kind: DeviceTrackRemoval.Kind? {
            switch self {
            case .music: return .music
            case .podcasts: return .podcasts
            case .audiobooks: return .audiobooks
            case .videos: return .videos
            case .summary, .photos: return nil
            }
        }

        /// "3 songs on this iPod".
        func count(_ n: Int) -> String {
            let noun: String
            switch self {
            case .podcasts: noun = n == 1 ? "episode" : "episodes"
            case .audiobooks: noun = n == 1 ? "audiobook" : "audiobooks"
            case .videos: noun = n == 1 ? "video" : "videos"
            case .photos: noun = n == 1 ? "photo" : "photos"
            default: noun = n == 1 ? "song" : "songs"
            }
            return "\(n) \(noun) on this iPod"
        }
    }
    @State var tab: Tab = .summary
    /// The iPod's songs, read when the Music tab opens; nil until then.
    @State var onDeviceTracks: [OnDeviceMusicService.OnDeviceTrack]?
    /// The other tabs' lists (podcasts, audiobooks, videos).
    @State var songs: [TrackRow]?
    @State var deviceArtworkFolder: URL?
    @State var onlyNotInLibrary = false
    @State var selectedSongIDs: [String] = []
    @State var songsKey = ""
    @State var isDeleting = false
    @State private var selectionRevision = 0
    private final class SelectionObserverToken {}
    @State private var selectionObserverToken = SelectionObserverToken()

    /// One publication when changing devices: no cascade of per-option view updates.
    struct PageState {
        var device: IPodDevice
        var contents: DeviceContents?
        var savedOptions: DeviceOptions?
        var isRenaming = false
        var newName = ""
        var renamed: String?
        var renameInProgress = false
        var nameInputRules: DeviceNameInputRules = .general
        var displayName: String {
            if renameInProgress { return newName }
            if let renamed { return renamed }
            if let name = contents?.name, !name.isEmpty { return name }
            return device.displayName
        }
        mutating func beginRename(to name: String) {
            newName = name
            renameInProgress = true
            isRenaming = false
        }
        mutating func completeRename(to name: String) {
            renamed = name
            renameInProgress = false
        }
        mutating func restoreRenameDraft(_ name: String) {
            newName = name
            isRenaming = true
            renameInProgress = false
        }
        var musicChoice: MusicChoice? = .entireLibrary
        var selectedPlaylists: Set<String> = []
        var syncPodcasts = true
        var syncVideos = true
        var syncAudiobooks = true
        var syncPhotos = true
        var removeUnknownTracks = false
        var albumArtistGrouping = true
        var tagRules = DeviceTagRules.repriseOS
        var manualSyncSelection = false

        init(device: IPodDevice, snapshot: DevicePageCache.Snapshot?) {
            self.device = device
            contents = snapshot?.contents
            savedOptions = snapshot?.options
            nameInputRules = snapshot?.nameInputRules ?? (device.isSimulated ? .general : .fat)
            let o = snapshot?.options ?? DeviceOptions()
            musicChoice = o.syncAllMusic ? .entireLibrary : .selectedPlaylists
            selectedPlaylists = Set(o.selectedPlaylistIDs)
            syncPodcasts = o.syncPodcasts; syncVideos = o.syncVideos
            syncAudiobooks = o.syncAudiobooks; syncPhotos = o.syncPhotos
            removeUnknownTracks = o.removeUnknownTracks
            albumArtistGrouping = o.useAlbumArtistForGrouping
            tagRules = o.tagRules ?? .repriseOS
            manualSyncSelection = o.isManualSyncSelection
        }
    }
    @State var page: PageState
    typealias DeviceContents = DeviceContentsSummary

    init(device: IPodDevice, library: Library, libraryTracks: [LibraryTrack] = [], revision: Int = 0, isBusy: Bool = false, isImporting: Bool = false, onEject: @escaping () -> Void, onSync: (() -> Void)? = nil, onRename: @escaping (String) -> Void = { _ in }, onImportSongs: (([OnDeviceMusicService.OnDeviceTrack]) -> Void)? = nil, onPlayTrack: ((TrackRow, [TrackRow], URL?) -> Void)? = nil, onContentsChanged: @escaping () -> Void = {}) {
        self.device = device; self.library = library; self.libraryTracks = libraryTracks; self.revision = revision
        self.onEject = onEject; self.onSync = onSync; self.onRename = onRename; self.isBusy = isBusy; self.isImporting = isImporting
        self.onImportSongs = onImportSongs; self.onPlayTrack = onPlayTrack
        self.onContentsChanged = onContentsChanged
        _page = State(wrappedValue: PageState(device: device, snapshot: DevicePageCache.shared.cached(for: device)))
    }

    enum MusicChoice: String, CaseIterable, CustomStringConvertible {
        case entireLibrary = "Entire library"
        case selectedPlaylists = "Selected playlists"
        var description: String { rawValue }
    }

    var body: some View {
        Group {
            #if canImport(AppKitBackend)
            switch tab {
            case .summary:
                // The page scrolls under its tabs, which read as part of the toolbar. It's described
                // once (`summarySpec`) and drawn with native controls.
                NativePage(spec: summarySpec, topInset: titleBarHeight + Double(Self.tabStrip) + Double(Self.contentGap) + 12,
                           reflectionBand: Double(Self.tabStrip), onEvent: handle)
                    .overlay(alignment: .top) { tabBar }
            case .photos:
                VStack(spacing: 0) { tabBar; DevicePhotoGrid(device: device, revision: revision).padding(.top, Self.contentGap) }
            default:
                VStack(spacing: 0) { tabBar; listTab.padding(.top, Self.contentGap) }
            }
            #else
            VStack(spacing: 0) {
                tabBar
                switch tab {
                case .summary: devicePage
                case .music: musicTab
                default: kindTab
                }
            }
            #endif
        }
        .disabled(page.renameInProgress)
        .task(id: device.id + "-\(revision)") {
            SyncSelectionController.shared.observe(selectionObserverToken) {
                selectionRevision &+= 1
                if let cached = DevicePageCache.shared.cached(for: device) {
                    page.manualSyncSelection = cached.options.isManualSyncSelection
                } else if SyncSelectionController.shared.activeDevice == device {
                    page.manualSyncSelection = SyncSelectionController.shared.isManual
                }
            }
            await loadContents()
        }
        .task(id: device.id + "-\(revision)-\(tab.rawValue)") {
            if tab == .music { await loadSongs() } else if let kind = tab.kind { await loadKindSongs(kind) }
        }
    }

    private var displayedTracks: [OnDeviceMusicService.OnDeviceTrack] {
        let base = onDeviceTracks ?? []
        return onlyNotInLibrary ? base.filter { !$0.inLibrary } : base
    }

    private var displayedRows: [TrackRow] {
        displayedTracks.map { t in
            TrackRow(id: t.id, title: t.title, artist: t.artist, album: t.album,
                     number: t.trackNumber > 0 ? "\(t.trackNumber)" : "",
                     year: t.year > 0 ? "\(t.year)" : "",
                     duration: formatDuration(Int(t.durationMs)),
                     path: t.filePath,
                     artworkKey: t.artworkKey,
                     dateAdded: t.dateAdded)
        }
    }

    private var selectedTracks: [OnDeviceMusicService.OnDeviceTrack] {
        let byID = Dictionary(displayedTracks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return selectedSongIDs.compactMap { byID[$0] }
    }

    private var tabBar: some View {
        #if canImport(AppKitBackend)
        DeviceTabStrip(titles: Tab.allCases.map(\.rawValue), selected: Tab.allCases.firstIndex(of: tab) ?? 0,
                       onSelect: { tab = Tab.allCases[$0] })
            .frame(height: Self.tabStrip)
            .padding(.top, Int(titleBarHeight))
        #else
        HStack(spacing: 4) {
            Spacer()
            ForEach(Tab.allCases, id: \.self) { item in
                Button(item.rawValue) { tab = item }
                    .buttonStyle(.borderless)
                    .font(.system(size: 13, weight: tab == item ? .bold : .regular))
                    .foregroundColor(tab == item ? MacColor.accent : MacColor.secondaryText)
                    .padding(.horizontal, 10)
            }
            Spacer()
        }
        .padding(.vertical, 6)
        #endif
    }

    /// The height of the tab strip under the toolbar.
    static let tabStrip = 44
    /// Room between the tabs and the tab's content.
    static let contentGap = 15

    /// Every song on the iPod in one list. Delete (or the row menu) removes the selection
    /// from the iPod at once, after a confirmation.
    @ViewBuilder
    private var listTab: some View {
        if tab == .music { musicTab } else { kindTab }
    }

    /// Podcasts, audiobooks and videos on the iPod: one list each, deletable.
    @ViewBuilder
    private var kindTab: some View {
        if let songs {
            VStack(alignment: .leading, spacing: 0) {
                Text(tab.count(songs.count))
                    .font(.system(size: 11))
                    .foregroundColor(MacColor.secondaryText)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 6)
                TrackTable(rows: songs, isActive: tab.kind != nil,
                           currentPlaylistID: isBusy || isDeleting ? nil : Self.musicListID,
                           onRemoveFromPlaylist: { ids, _ in deleteSongs(ids) },
                           viewKey: songsKey, sortScope: songsKey, listKind: .ipod,
                           removeTitle: "Delete from iPod")
            }
        } else {
            VStack { Spacer(); Text("Reading the iPod…").foregroundColor(MacColor.secondaryText); Spacer() }
                .frame(maxWidth: .infinity)
        }
    }

    /// Every song on the iPod in one list (Music tab), importable.
    @ViewBuilder
    private var musicTab: some View {
        if let onDeviceTracks {
            let visible = displayedRows
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    Text(onlyNotInLibrary
                         ? "\(visible.count) of \(onDeviceTracks.count) song\(onDeviceTracks.count == 1 ? "" : "s") not in this library"
                         : "\(onDeviceTracks.count) song\(onDeviceTracks.count == 1 ? "" : "s") on this iPod")
                        .font(.system(size: 11))
                        .foregroundColor(MacColor.secondaryText)
                    Spacer()
                    Toggle("Only songs not in this library", isOn: $onlyNotInLibrary)
                    Button("Import Selected…") { importSelectedSongs() }
                        .disabled(selectedSongIDs.isEmpty || isBusy || isDeleting || isImporting || onImportSongs == nil)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 6)
                TrackTable(rows: visible, isActive: tab == .music,
                           onPlay: { row, queue in onPlayTrack?(row, queue, deviceArtworkFolder) },
                           artworkFolder: deviceArtworkFolder,
                           currentPlaylistID: isBusy || isDeleting ? nil : Self.musicListID,
                           onRemoveFromPlaylist: { ids, _ in deleteSongs(ids) },
                           onSelectionChange: { ids in selectedSongIDs = ids },
                           viewKey: songsKey, sortScope: songsKey, listKind: .ipod,
                           removeTitle: "Delete from iPod")
            }
        } else {
            VStack { Spacer(); Text("Reading the iPod…").foregroundColor(MacColor.secondaryText); Spacer() }
                .frame(maxWidth: .infinity)
        }
    }

    private static let musicListID = "ipod-music"

    @ViewBuilder
    private var devicePage: some View {
        devicePageScroll(minHeight: nil)
    }

    private func devicePageScroll(minHeight: Double?) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                if device.supportLevel == .unsupported {
                    unsupportedBanner
                } else if device.supportLevel == .experimental {
                    experimentalBanner
                }
                capacity
                syncPanel
                optionsPanel.disabled(page.savedOptions == nil)
                actionsPanel
            }
            .padding(24)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
            .frame(minHeight: minHeight, alignment: .top)
        }
    }

    /// The sync options as stored on the iPod.
    private var options: DeviceOptions {
        DeviceOptions(syncAllMusic: page.musicChoice != .selectedPlaylists, selectedPlaylistIDs: page.selectedPlaylists.sorted(),
                      syncPodcasts: page.syncPodcasts, syncVideos: page.syncVideos, syncAudiobooks: page.syncAudiobooks,
                      syncPhotos: page.syncPhotos, removeUnknownTracks: page.removeUnknownTracks,
                      useAlbumArtistForGrouping: page.albumArtistGrouping, tagRules: page.tagRules,
                      manualSyncSelection: page.manualSyncSelection)
    }

    /// The connection-owned cache saves a burst once, even if this page disappears meanwhile.
    private func saveOptions() {
        let current = options
        guard page.device == device, let saved = page.savedOptions, saved != current else { return }
        DevicePageCache.shared.stage(current, for: device)
        page.savedOptions = current
    }

    private func preference<Value>(_ key: WritableKeyPath<PageState, Value>) -> Binding<Value> {
        Binding(get: { page[keyPath: key] }, set: { value in
            page[keyPath: key] = value
            saveOptions()
        })
    }

    private var displayName: String { page.displayName }

    private func nameFieldWidth(_ text: String) -> Int {
        #if canImport(AppKitBackend)
        let font = NSFont.systemFont(ofSize: 26, weight: .bold)
        let measured = (text as NSString).size(withAttributes: [.font: font]).width
        // Borderless NSTextField only needs its tiny cell inset; keep the action against the name.
        return max(72, min(520, Int(ceil(measured)) + 4))
        #else
        return max(72, min(520, page.newName.count * 16 + 20))
        #endif
    }

    // MARK: Sections

    private var header: some View {
        HStack(alignment: .center, spacing: 18) {
            #if canImport(AppKitBackend)
                MacVolumeIcon(device: device)
            #else
                Symbol(name: "ipod", size: 80, pointSize: 56, tint: .accent)
                    .background(RoundedRectangle(cornerRadius: 16).fill(MacColor.accent.opacity(0.1)))
            #endif
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .center, spacing: 3) {
                    if page.isRenaming {
                        TextField("Name", text: $page.newName)
                            // Match the rendered title instead of opening a full-width editor.
                            .frame(width: nameFieldWidth(page.newName), height: 34)
                            .font(.system(size: 26, weight: .bold))
                            .onSubmit { rename() }
                        Button("Rename") { rename() }
                        Button("Cancel") { page.isRenaming = false }
                    } else {
                        Text(displayName).font(.system(size: 26, weight: .bold))
                        Button {
                            page.newName = displayName
                            page.isRenaming = true
                        } label: {
                            Symbol(name: "pencil", size: 16, pointSize: 13, tint: .secondary)
                                .frame(width: 16, height: 31, alignment: .center)
                        }
                        .buttonStyle(.borderless)
                        .help("Rename")
                    }
                }
                Text([device.displayModelName, device.capacityLabel].compactMap { $0 }.joined(separator: " · "))
                    .foregroundColor(MacColor.secondaryText)
                HStack(spacing: 12) {
                    if let s = device.serialNumber { Text("Serial \(s)") }
                    if device.isSimulated {
                        HStack(spacing: 4) {
                            Symbol(name: "folder", size: 12, pointSize: 10, tint: .tertiary)
                            Text("Simulated iPod folder")
                        }
                    }
                    Text("Never synced with iPod Pro Max")
                }
                .font(.system(size: 10))
                .foregroundColor(MacColor.tertiaryText)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var unsupportedBanner: some View {
        banner(color: MacColor.redTint, icon: "xmark.octagon.fill", title: "This iPod isn't supported yet",
               text: "\(device.displayModelName) needs a database signature that iPod Pro Max 1.0 can't produce. iPod Video, iPod nano (1st & 2nd gen), iPod photo, iPod mini, iPod classic and the original click-wheel iPods are fully supported.")
    }

    private var experimentalBanner: some View {
        banner(color: MacColor.orangeTint, icon: "flask.fill", title: "Experimental support",
               text: device.generation == .unknown
                   ? "iPod Pro Max couldn't identify this model from its SysInfo file. Syncing should work for classic click-wheel iPods, but album art may not display."
                   : "\(device.displayModelName) uses a signed database. iPod Pro Max signs it, but this model hasn't been verified yet. Keep a backup of anything important on the iPod.")
    }

    private func banner(color: SystemColor, icon: String, title: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Symbol(name: icon, size: 20, pointSize: 15, tint: .color(color))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .bold))
                Text(text).font(.system(size: 12)).foregroundColor(MacColor.secondaryText)
            }
            Spacer()
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10).fill(color.color.opacity(0.08)))
    }

    private var capacity: some View {
        let stats = page.contents?.stats ?? IPodDevice.VolumeStats(total: 0, free: 0)
        let music = page.contents?.musicBytes ?? 0
        let podcasts = page.contents?.podcastBytes ?? 0
        let videos = page.contents?.videoBytes ?? 0
        let audiobooks = page.contents?.audiobookBytes ?? 0
        let photos = page.contents?.photoBytes ?? 0
        let used = max(stats.used, music + podcasts + videos + audiobooks + photos)
        let other = max(used - music - podcasts - videos - audiobooks - photos, 0)
        let segments: [(Color, Int64)] = [
            (MacColor.blue, music), (MacColor.purple, podcasts), (MacColor.orange, videos),
            (MacColor.pink, audiobooks), (MacColor.green, photos), (MacColor.gray.opacity(0.6), other),
        ]
        return VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                HStack(spacing: 1) {
                    if stats.total > 0 {
                        ForEach(segments.indices, id: \.self) { i in
                            segments[i].0.frame(width: geo.size.width * Double(segments[i].1) / Double(stats.total), height: 18)
                        }
                    }
                    MacColor.secondaryText.opacity(0.12).frame(height: 18)
                }
            }
            .frame(height: 18)
            .cornerRadius(6)
            HStack(spacing: 18) {
                legend(MacColor.blue, "Music", bytes(music), detail: page.contents.map { "\($0.songs) songs" })
                legend(MacColor.purple, "Podcasts", bytes(podcasts), detail: page.contents.map { "\($0.podcasts) episodes" })
                if videos > 0 { legend(MacColor.orange, "Videos", bytes(videos), detail: page.contents.map { "\($0.videos)" }) }
                if audiobooks > 0 { legend(MacColor.pink, "Audiobooks", bytes(audiobooks), detail: page.contents.map { "\($0.audiobooks)" }) }
                if photos > 0 { legend(MacColor.green, "Photos", bytes(photos), detail: page.contents.map { "\($0.photos)" }) }
                legend(MacColor.gray, "Other", bytes(other))
                legend(MacColor.secondaryText.opacity(0.3), "Free", bytes(stats.free))
                if stats.total > 0 { Text("\(bytes(stats.total)) total").foregroundColor(MacColor.secondaryText).legendFixedSize() }
            }
            .font(.system(size: 10))
            if let e = page.contents?.readError {
                HStack(spacing: 4) {
                    Symbol(name: "exclamationmark.triangle", size: 12, pointSize: 10, tint: .color(MacColor.orangeTint))
                    Text(e).foregroundColor(MacColor.orange)
                }
                .font(.system(size: 10))
            }
        }
    }

    private func legend(_ color: Color, _ name: String, _ value: String, detail: String? = nil) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(name).bold()
            Text(value)
            if let detail { Text("(\(detail))").foregroundColor(MacColor.secondaryText) }
        }
        .legendFixedSize()
    }

    private var syncPanel: some View {
        let _ = selectionRevision
        let isManual = SyncSelectionController.shared.activeDevice == device
            ? SyncSelectionController.shared.isManual
            : page.manualSyncSelection
        return GroupBox {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Ready to sync").font(.system(size: 13, weight: .bold))
                    Text(planSummary).foregroundColor(MacColor.secondaryText).font(.system(size: 12)).lineLimit(2)
                    HStack(spacing: 8) {
                        Text(isManual ? "Selection: Manual (new songs stay unchecked)" : "Selection: Automatic (all songs)")
                            .font(.system(size: 11))
                            .foregroundColor(MacColor.secondaryText)
                        if isManual {
                            Button("Switch to Automatic…") {
                                switchToAutomaticSelection()
                            }
                            .buttonStyle(.borderless)
                            .font(.system(size: 11))
                            .foregroundColor(MacColor.accent)
                            .disabled(isBusy)
                        }
                    }
                }
                Spacer()
                ProminentButton(
                    title: isBusy ? "Syncing…" : "Sync",
                    icon: "arrow.triangle.2.circlepath",
                    enabled: !isBusy && !isDeleting && device.supportLevel != .unsupported && page.savedOptions != nil && onSync != nil
                ) {
                    saveOptions()
                    onSync?()
                }
                .help(isBusy ? "Synchronization in progress (use the player LCD to cancel)." : "Synchronize this iPod according to your checked songs and options.")
            }
        }
    }

    private var planSummary: String {
        let _ = selectionRevision
        let allRows = library.allRows
        let selectedCount: Int
        if SyncSelectionController.shared.activeDevice == device {
            selectedCount = allRows.reduce(0) { $0 + (SyncSelectionController.shared.isIncluded(trackID: $1.id) ? 1 : 0) }
        } else {
            selectedCount = allRows.count
        }
        var parts = ["\(selectedCount) of \(allRows.count) song\(allRows.count == 1 ? "" : "s")"]
        if page.syncPhotos && device.generation.supportsPhotos { parts.append("photos from your whole library") }
        let playlists = page.musicChoice == .selectedPlaylists ? page.selectedPlaylists.count : library.playlists.count
        if playlists > 0 { parts.append("\(playlists) playlist\(playlists == 1 ? "" : "s")") }
        return parts.joined(separator: ", ")
    }

    // MARK: The summary page, described once

    /// Everything the summary tab shows, for every platform's renderer.
    var summarySpec: PageSpec {
        var blocks: [PageBlock] = [.header(PageHeader(
            volumePath: device.mountPoint.path, name: displayName, renamable: true,
            subtitle: [device.displayModelName, device.capacityLabel].compactMap { $0 }.joined(separator: " · "),
            details: [device.serialNumber.map { PageDetail(text: "Serial \($0)") },
                      device.isSimulated ? PageDetail(icon: "folder", text: "Simulated iPod folder") : nil,
                      PageDetail(text: "Never synced with iPod Pro Max")].compactMap { $0 }, device: device, nameRules: page.nameInputRules))]
        if device.supportLevel == .unsupported {
            blocks.append(.banner(id: "unsupported", tone: .red, icon: "xmark.octagon.fill", title: unsupportedTitle, text: unsupportedText))
        } else if device.supportLevel == .experimental {
            blocks.append(.banner(id: "experimental", tone: .orange, icon: "flask.fill", title: "Experimental support", text: experimentalText))
        }
        blocks.append(.storage(storageSpec))
        let _ = selectionRevision
        let isManual = SyncSelectionController.shared.activeDevice == device
            ? SyncSelectionController.shared.isManual : page.manualSyncSelection
        let selection = isManual ? "Selection: Manual (new songs stay unchecked)" : "Selection: Automatic (all songs)"
        blocks.append(.status(id: "sync", title: isBusy ? "Syncing…" : "Ready to sync", text: planSummary + "\n" + selection,
                              button: PageButton(id: "sync", title: isBusy ? "Syncing…" : "Sync", icon: "arrow.triangle.2.circlepath",
                                                 enabled: !isBusy && !isDeleting && device.supportLevel != .unsupported && page.savedOptions != nil && onSync != nil,
                                                 prominent: true,
                                                 help: isBusy ? "Synchronization in progress (use the player LCD to cancel)." : "Synchronize this iPod according to your checked songs and options.")))
        blocks.append(.card(id: "options", title: "Sync Options", rows: optionRows, enabled: page.savedOptions != nil))
        blocks.append(.buttons(id: "actions", leading: [
            PageButton(id: "eject", title: device.isSimulated ? "Detach Folder" : "Eject", icon: "eject", enabled: !isBusy),
            PageButton(id: "import", title: "Import Songs from iPod…", icon: "square.and.arrow.down",
                       enabled: !(device.supportLevel == .unsupported || isBusy || isDeleting || isImporting || onImportSongs == nil)),
            PageButton(id: "reveal", title: "Show in \(fileManagerName)", icon: "folder"),
        ], trailing: (isManual ? [PageButton(id: "automatic", title: "Switch to Automatic…", enabled: !isBusy)] : []) + [PageButton(id: "forget", title: "Forget iPod", enabled: false)]))
        return PageSpec(blocks: blocks)
    }

    private var unsupportedTitle: String { "This iPod isn't supported yet" }
    private var unsupportedText: String {
        "\(device.displayModelName) needs a database signature that iPod Pro Max 1.0 can't produce. iPod Video, iPod nano (1st & 2nd gen), iPod photo, iPod mini, iPod classic and the original click-wheel iPods are fully supported."
    }
    private var experimentalText: String {
        device.generation == .unknown
            ? "iPod Pro Max couldn't identify this model from its SysInfo file. Syncing should work for classic click-wheel iPods, but album art may not display."
            : "\(device.displayModelName) uses a signed database. iPod Pro Max signs it, but this model hasn't been verified yet. Keep a backup of anything important on the iPod."
    }

    private var storageSpec: PageStorage {
        let stats = page.contents?.stats ?? IPodDevice.VolumeStats(total: 0, free: 0)
        let c = page.contents
        let music = c?.musicBytes ?? 0, podcasts = c?.podcastBytes ?? 0, videos = c?.videoBytes ?? 0
        let audiobooks = c?.audiobookBytes ?? 0, photos = c?.photoBytes ?? 0
        let used = max(stats.used, music + podcasts + videos + audiobooks + photos)
        let other = max(used - music - podcasts - videos - audiobooks - photos, 0)
        typealias L = PageStorage.Legend
        var legend = [L(tone: .accent, name: "Music", value: bytes(music), detail: c.map { "\($0.songs) songs" }),
                      L(tone: .purple, name: "Podcasts", value: bytes(podcasts), detail: c.map { "\($0.podcasts) episodes" })]
        if videos > 0 { legend.append(L(tone: .orange, name: "Videos", value: bytes(videos), detail: c.map { "\($0.videos)" })) }
        if audiobooks > 0 { legend.append(L(tone: .pink, name: "Audiobooks", value: bytes(audiobooks), detail: c.map { "\($0.audiobooks)" })) }
        if photos > 0 { legend.append(L(tone: .green, name: "Photos", value: bytes(photos), detail: c.map { "\($0.photos)" })) }
        legend += [L(tone: .gray, name: "Other", value: bytes(other)), L(tone: .free, name: "Free", value: bytes(stats.free))]
        return PageStorage(total: stats.total,
                           segments: [.init(tone: .accent, bytes: music), .init(tone: .purple, bytes: podcasts), .init(tone: .orange, bytes: videos),
                                      .init(tone: .pink, bytes: audiobooks), .init(tone: .green, bytes: photos), .init(tone: .gray, bytes: other)],
                           legend: legend, totalLabel: stats.total > 0 ? "\(bytes(stats.total)) total" : nil,
                           warning: c?.readError)
    }

    private var optionRows: [PageRow] {
        var rows: [PageRow] = [.choice(id: "music", label: "Music:", options: MusicChoice.allCases.map(\.rawValue),
                                       selected: MusicChoice.allCases.firstIndex(of: page.musicChoice ?? .entireLibrary) ?? 0, style: .radio)]
        if page.musicChoice == .selectedPlaylists {
            if library.playlists.isEmpty {
                rows.append(.caption(id: "no-playlists", text: "No playlists yet. Create one from the Music view.", indent: true))
            } else {
                rows += library.playlists.map { .toggle(id: "playlist:" + $0.id, title: $0.name, isOn: page.selectedPlaylists.contains($0.id), indent: true) }
            }
        }
        rows.append(.divider(id: "d1"))
        rows.append(.toggle(id: "syncPodcasts", title: "Sync podcasts", isOn: page.syncPodcasts, enabled: device.supportsPodcasts))
        if !device.supportsPodcasts { rows.append(.caption(id: "no-podcasts", text: "This iPod's firmware has no Podcasts menu.")) }
        rows.append(.toggle(id: "syncVideos", title: "Sync videos", isOn: page.syncVideos))
        rows.append(.toggle(id: "syncAudiobooks", title: "Sync audiobooks", isOn: page.syncAudiobooks))
        rows.append(.toggle(id: "syncPhotos", title: "Sync photos", isOn: page.syncPhotos, enabled: device.generation.supportsPhotos))
        if !device.generation.supportsPhotos { rows.append(.caption(id: "no-photos", text: "This iPod has no color screen for photos.")) }
        rows.append(.toggle(id: "removeUnknownTracks", title: "Remove songs that aren't in this library", isOn: page.removeUnknownTracks))
        rows.append(.caption(id: "remove-caption", text: "When on, songs that were put on the iPod by iTunes or another Mac are deleted during sync so the iPod mirrors this library. Turn it off to keep them."))
        rows.append(.divider(id: "d2"))
        rows.append(.toggle(id: "albumArtistGrouping", title: "Use Album Artist for Grouping", isOn: page.albumArtistGrouping))
        rows.append(.caption(id: "grouping-caption", text: "Replaces the Artist tag with Album Artist on this iPod so albums stay grouped in the Artists view. Your library files are not modified."))
        rows.append(.divider(id: "d3"))
        rows.append(.choice(id: "firmware", label: "", options: DeviceTagRules.Firmware.allCases.map(\.title),
                            selected: DeviceTagRules.Firmware.allCases.firstIndex(of: page.tagRules.firmware) ?? 0, style: .menu))
        rows += DeviceTagRules.Option.allCases.map { option in
            .toggle(id: "rule:" + option.rawValue, title: option.title, isOn: page.tagRules[keyPath: option.keyPath], enabled: option.isEnabled(in: page.tagRules))
        }
        rows.append(.caption(id: "firmware-caption", text: DeviceTagRules.firmwareCaption))
        return rows
    }

    /// What the user did on the summary page, whichever platform drew it.
    func handle(_ event: PageEvent) {
        switch event {
        case let .renamed(name):
            rename(name)
        case let .pressed(id):
            switch id {
            case "eject": onEject()
            case "sync": saveOptions(); onSync?()
            case "import": handleImportButtonClick()
            case "automatic": switchToAutomaticSelection()
            case "reveal": showInFileManager(device.mountPoint)
            default: break
            }
        case let .chose(id, index):
            if id == "music", MusicChoice.allCases.indices.contains(index) {
                page.musicChoice = MusicChoice.allCases[index]
            } else if id == "firmware", DeviceTagRules.Firmware.allCases.indices.contains(index) {
                let firmware = DeviceTagRules.Firmware.allCases[index]
                guard firmware != page.tagRules.firmware else { return }
                page.tagRules = .preset(firmware)
            } else { return }
            saveOptions()
        case let .toggled(id, on):
            if id.hasPrefix("playlist:") {
                let playlist = String(id.dropFirst("playlist:".count))
                if on { page.selectedPlaylists.insert(playlist) } else { page.selectedPlaylists.remove(playlist) }
            } else if id.hasPrefix("rule:"), let option = DeviceTagRules.Option(rawValue: String(id.dropFirst("rule:".count))) {
                page.tagRules[keyPath: option.keyPath] = on
            } else {
                switch id {
                case "syncPodcasts": page.syncPodcasts = on
                case "syncVideos": page.syncVideos = on
                case "syncAudiobooks": page.syncAudiobooks = on
                case "syncPhotos": page.syncPhotos = on
                case "removeUnknownTracks": page.removeUnknownTracks = on
                case "albumArtistGrouping": page.albumArtistGrouping = on
                default: return
                }
            }
            saveOptions()
        }
    }

    private func switchToAutomaticSelection() {
        #if canImport(AppKit)
        let alert = NSAlert()
        alert.messageText = "Switch to Automatic Sync Selection?"
        alert.informativeText = "All songs in your library will be checked for \"\(displayName)\", and new songs added later will be selected automatically."
        alert.addButton(withTitle: "Switch to Automatic")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        #endif
        page.manualSyncSelection = false
        SyncSelectionController.shared.resetToAutomatic(for: device)
        saveOptions()
    }

    private var optionsPanel: some View {
        GroupBox(title: "Sync Options") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 8) {
                    Text("Music:")
                    RadioGroup(options: MusicChoice.allCases, selection: preference(\.musicChoice))
                }
                if page.musicChoice == .selectedPlaylists {
                    if library.playlists.isEmpty {
                        Caption("No playlists yet. Create one from the Music view.").padding(.leading, 20)
                    } else {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(library.playlists, id: \.id) { pl in
                                CheckboxRow(title: pl.name, isOn: Binding(
                                    get: { page.selectedPlaylists.contains(pl.id) },
                                    set: { on in
                                        if on { page.selectedPlaylists.insert(pl.id) } else { page.selectedPlaylists.remove(pl.id) }
                                        saveOptions()
                                    }))
                            }
                        }
                        .padding(.leading, 20)
                    }
                }
                Divider()
                CheckboxRow(title: "Sync podcasts", isOn: preference(\.syncPodcasts)).disabled(!device.supportsPodcasts)
                if !device.supportsPodcasts {
                    Caption("This iPod's firmware has no Podcasts menu.")
                }
                CheckboxRow(title: "Sync videos", isOn: preference(\.syncVideos))
                CheckboxRow(title: "Sync audiobooks", isOn: preference(\.syncAudiobooks))
                CheckboxRow(title: "Sync photos", isOn: preference(\.syncPhotos)).disabled(!device.generation.supportsPhotos)
                if !device.generation.supportsPhotos {
                    Caption("This iPod has no color screen for photos.")
                }
                CheckboxRow(title: "Remove songs that aren't in this library", isOn: preference(\.removeUnknownTracks))
                Caption("When on, songs that were put on the iPod by iTunes or another Mac are deleted during sync so the iPod mirrors this library. Turn it off to keep them.")
                Divider()
                CheckboxRow(title: "Use Album Artist for Grouping", isOn: preference(\.albumArtistGrouping))
                Caption("Replaces the Artist tag with Album Artist on this iPod so albums stay grouped in the Artists view. Your library files are not modified.")
                Divider()
                Picker(of: DeviceTagRules.Firmware.allCases.map(\.title), selection: Binding(
                    get: { page.tagRules.firmware.title },
                    set: { title in
                        guard let f = DeviceTagRules.Firmware.allCases.first(where: { $0.title == title }), f != page.tagRules.firmware else { return }
                        page.tagRules = .preset(f); saveOptions()
                    }))
                ForEach(DeviceTagRules.Option.allCases, id: \.rawValue) { option in
                    CheckboxRow(title: option.title, isOn: preference((\PageState.tagRules).appending(path: option.keyPath)))
                        .disabled(!option.isEnabled(in: page.tagRules))
                }
                Caption(DeviceTagRules.firmwareCaption)
            }
        }
    }

    private var actionsPanel: some View {
        HStack(spacing: 12) {
            LabelButton(title: device.isSimulated ? "Detach Folder" : "Eject", icon: "eject") { onEject() }
                .disabled(isBusy)
            LabelButton(title: "Import Songs from iPod…", icon: "square.and.arrow.down") {
                handleImportButtonClick()
            }
            .disabled(device.supportLevel == .unsupported || isBusy || isDeleting || isImporting || onImportSongs == nil)
            LabelButton(title: "Show in \(fileManagerName)", icon: "folder") { showInFileManager(device.mountPoint) }
            Spacer()
            Button("Forget iPod") {}
                .disabled(true)
        }
    }

    // MARK: Actions

    private func loadKindSongs(_ kind: DeviceTrackRemoval.Kind) async {
        let dev = device
        let shown = tab
        if songsKey.hasSuffix("-" + shown.rawValue) == false { songs = nil }
        let rows = await Task.detached(priority: .userInitiated) { () -> [TrackRow]? in
            guard let db = try? dev.readDatabase() else { return nil }
            return DeviceTrackRemoval.tracks(in: db, kind: kind).map { t in
                TrackRow(id: String(t.dbid), title: t.title ?? "", artist: t.artist ?? "", album: t.album ?? "",
                         number: t.trackNumber > 0 ? "\(t.trackNumber)" : "", year: t.year > 0 ? "\(t.year)" : "",
                         duration: formatDuration(Int(t.durationMs)), path: t.fileURL(mountPoint: dev.mountPoint)?.path,
                         dateAdded: t.timeAdded)
            }
        }.value
        guard !Task.isCancelled, device == dev, tab == shown else { return }
        songs = rows ?? []
        songsKey = dev.id + "-\(revision)-" + shown.rawValue
    }

    private func handleImportButtonClick() {
        if tab != .music {
            tab = .music
            if selectedSongIDs.isEmpty {
                PlayerActivityController.shared.notice("Select songs in Music on this iPod to import.")
            }
            return
        }
        importSelectedSongs()
    }

    private func importSelectedSongs() {
        let targets = selectedTracks
        guard !targets.isEmpty else {
            PlayerActivityController.shared.notice("Select songs in the list to import.")
            return
        }
        onImportSongs?(targets)
    }

    private func loadSongs() async {
        let dev = device
        let tracks = libraryTracks
        if let cached = DevicePageCache.shared.refreshMusicMembership(for: dev, libraryTracks: tracks) {
            onDeviceTracks = cached.tracks
            deviceArtworkFolder = cached.artworkFolder
            songsKey = dev.id + "-\(revision)"
            return
        }
        let snapshot = await DevicePageCache.shared.loadMusic(for: dev, libraryTracks: tracks)
        guard !Task.isCancelled, device == dev else { return }
        onDeviceTracks = snapshot?.tracks ?? []
        deviceArtworkFolder = snapshot?.artworkFolder
        songsKey = dev.id + "-\(revision)"
    }

    private func deleteSongs(_ ids: [String]) {
        let dbids = Set(ids.compactMap(UInt64.init))
        guard !dbids.isEmpty, !isBusy, !isDeleting, confirmDeleteFromIPod(count: dbids.count) else { return }
        let dev = device
        // Checked again after the alert: holds the iPod so no transfer writes it meanwhile.
        guard MusicTransfer.shared.beginEdit(dev) else {
            PlayerActivityController.shared.notice("The iPod is busy. Try again when the transfer ends.")
            return
        }
        isDeleting = true
        let activityID = "ipod-delete-" + dev.id
        PlayerActivityController.shared.begin(activityID, kind: .sync, title: "Deleting from \(dev.displayName)")
        Task {
            let failure = await Task.detached(priority: .userInitiated) { () -> String? in
                do { try DeviceTrackRemoval.remove(dbids: dbids, from: dev); return nil }
                catch { return error.localizedDescription }
            }.value
            isDeleting = false
            MusicTransfer.shared.endEdit(dev)
            PlayerActivityController.shared.finish(activityID, error: failure.map { "Couldn't delete from the iPod: \($0)" })
            if failure == nil { onDeviceTracks = onDeviceTracks?.filter { !dbids.contains($0.dbid) } }
            if failure == nil { songs = songs?.filter { !dbids.contains(UInt64($0.id) ?? 0) } }
            onContentsChanged()
        }
    }

    private func loadContents() async {
        if page.device != device {
            page = PageState(device: device, snapshot: DevicePageCache.shared.cached(for: device))
        }
        guard let snapshot = await DevicePageCache.shared.load(device), !Task.isCancelled else { return }
        var refreshed = PageState(device: device, snapshot: snapshot)
        if page.device == device, page.isRenaming || page.renameInProgress {
            refreshed.isRenaming = page.isRenaming
            refreshed.renameInProgress = page.renameInProgress
            refreshed.newName = page.newName
            refreshed.renamed = page.renamed
        }
        page = refreshed
    }

    /// Written to the iPod at once, as the app does, so the new name shows even without a sync.
    private func rename(_ proposedName: String? = nil) {
        let name = (proposedName ?? page.newName).trimmingCharacters(in: .whitespaces)
        guard !isBusy, !page.renameInProgress else { return }
        if name == displayName { page.isRenaming = false; page.newName = displayName; return }
        let dev = device
        do { _ = try DeviceName.validate(name) }
        catch { PlayerActivityController.shared.notice(error.localizedDescription); return }
        // One publication: never leave editing with the old title before exposing the pending name.
        var submitted = page
        submitted.beginRename(to: name)
        page = submitted
        let activity = "rename-" + dev.id
        PlayerActivityController.shared.begin(activity, kind: .sync, title: "Renaming \(displayName)")
        Task {
            do {
                try await DeviceRenameController.shared.rename(dev, to: name)
                if page.device == dev {
                    var completed = page
                    completed.completeRename(to: name)
                    page = completed
                }
                onRename(name)
                PlayerActivityController.shared.finish(activity)
                PlayerActivityController.shared.notice("Renamed to \(name)")
            } catch {
                if page.device == dev {
                    var failed = page
                    failed.restoreRenameDraft(name)
                    page = failed
                }
                PlayerActivityController.shared.finish(activity, error: error.localizedDescription)
            }
        }
    }
}

// MARK: Pieces of the page

/// The Mac's system colors, which the app's page uses, for every platform.
enum MacColor {
    static let accentTint = SystemColor(light: 0x007AFF, dark: 0x0A84FF)
    static let purpleTint = SystemColor(light: 0xAF52DE, dark: 0xBF5AF2)
    static let orangeTint = SystemColor(light: 0xFF9500, dark: 0xFF9F0A)
    static let pinkTint = SystemColor(light: 0xFF2D55, dark: 0xFF375F)
    static let greenTint = SystemColor(light: 0x28CD41, dark: 0x32D74B)
    static let redTint = SystemColor(light: 0xFF3B30, dark: 0xFF453A)
    static let whiteTint = SystemColor(0xFFFFFF)

    static let accent = accentTint.color
    static let blue = accentTint.color
    static let purple = purpleTint.color
    static let orange = orangeTint.color
    static let pink = pinkTint.color
    static let green = greenTint.color
    static let red = redTint.color
    static let gray = SystemColor(0x8E8E93).color
    /// `secondaryLabelColor` and `tertiaryLabelColor`.
    static let secondaryText = Color.adaptive(light: Color(white: 0, opacity: 0.5), dark: Color(white: 1, opacity: 0.55))
    static let tertiaryText = Color.adaptive(light: Color(white: 0, opacity: 0.26), dark: Color(white: 1, opacity: 0.25))
    /// A GroupBox's fill and border.
    static let groupFill = Color.adaptive(light: Color(white: 0, opacity: 0.03), dark: Color(white: 1, opacity: 0.04))
    static let groupBorder = Color.adaptive(light: Color(white: 0, opacity: 0.08), dark: Color(white: 1, opacity: 0.08))
}

/// SwiftUI's GroupBox on macOS: an optional title above a rounded, lightly filled box.
struct GroupBox<Content: View>: View {
    var title: String?
    var content: Content

    init(title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title { Text(title).font(.system(size: 13, weight: .bold)).padding(.leading, 2) }
            content
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    ZStack {
                        RoundedRectangle(cornerRadius: 6).fill(MacColor.groupFill)
                        RoundedRectangle(cornerRadius: 6).stroke(MacColor.groupBorder)
                    }
                )
        }
    }
}

struct Caption: View {
    var text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.system(size: 10)).foregroundColor(MacColor.secondaryText)
    }
}

/// A Mac checkbox: the box, then its title (SwiftCrossUI's Toggle puts the title first, so its
/// own title stays empty).
struct CheckboxRow: View {
    var title: String
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 2) {
            Toggle("", isOn: $isOn).toggleStyle(.checkbox)
            Text(title).onTapGesture { isOn.toggle() }
        }
    }
}

/// Radio buttons: native on macOS and Windows; drawn on GTK, whose backend has none.
struct RadioGroup<Value: Equatable & CustomStringConvertible>: View {
    var options: [Value]
    @Binding var selection: Value?

    var body: some View {
        #if canImport(GtkBackend)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(0..<options.count), id: \.self) { (i: Int) in
                    HStack(spacing: 6) {
                        ZStack {
                            Circle().stroke(MacColor.secondaryText).frame(width: 14, height: 14)
                            if selection == options[i] { Circle().fill(MacColor.accent).frame(width: 8, height: 8) }
                        }
                        Text(options[i].description)
                    }
                    .onTapGesture { selection = options[i] }
                }
            }
        #else
            Picker(of: options, selection: $selection).pickerStyle(.radioGroup)
        #endif
    }
}

/// A bordered button with a symbol before its title, like SwiftUI's `Label` in a Button.
struct LabelButton: View {
    var title: String
    var icon: String
    var action: @MainActor @Sendable () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Symbol(name: icon, size: 14, pointSize: 12, tint: .primary)
                Text(title)
            }
        }
    }
}

/// `.borderedProminent` at `.large` size: accent fill, white title and symbol.
struct ProminentButton: View {
    var title: String
    var icon: String
    var enabled = true
    var action: @MainActor @Sendable () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Symbol(name: icon, size: 16, pointSize: 13, tint: .color(MacColor.whiteTint))
            Text(title).font(.system(size: 13)).foregroundColor(.white)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .frame(minWidth: 80)
        .background(RoundedRectangle(cornerRadius: 7).fill(enabled ? MacColor.accent : MacColor.accent.opacity(0.45)))
        .onTapGesture { if enabled { action() } }
    }
}

extension View {
    /// The legend's items keep their width instead of truncating, as in the app. Not on WinUI:
    /// there `fixedSize` inside the page overflows the stack (layout recursion) when it appears.
    @ViewBuilder
    func legendFixedSize() -> some View {
        #if os(Windows)
            self
        #else
            fixedSize()
        #endif
    }
}

func bytes(_ b: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: b, countStyle: .file)
}

var fileManagerName: String {
    #if os(macOS)
        "Finder"
    #elseif os(Windows)
        "Explorer"
    #else
        "Files"
    #endif
}

/// Opens the iPod in the system's file manager.
func showInFileManager(_ url: URL) {
    #if os(macOS)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    #else
        let process = Process()
        #if os(Windows)
            process.executableURL = URL(fileURLWithPath: "C:\\Windows\\explorer.exe")
            process.arguments = [FileOps.nativePath(url)]
        #else
            process.executableURL = URL(fileURLWithPath: "/usr/bin/xdg-open")
            process.arguments = [url.path]
        #endif
        try? process.run()
    #endif
}

/// Asks before songs are deleted from the iPod; they can't be brought back from there.
@MainActor
private func confirmDeleteFromIPod(count: Int) -> Bool {
    #if canImport(AppKit)
    let alert = NSAlert()
    alert.messageText = count == 1 ? "Delete this song from the iPod?" : "Delete \(count) songs from the iPod?"
    alert.informativeText = "They are removed from the iPod only. Your library and its files are not touched."
    alert.addButton(withTitle: "Delete")
    alert.addButton(withTitle: "Cancel")
    return alert.runModal() == .alertFirstButtonReturn
    #else
    return false // Windows and Linux: confirmation not built yet, so nothing is deleted.
    #endif
}
