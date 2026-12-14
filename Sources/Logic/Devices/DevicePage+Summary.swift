import Foundation
import iPodKit

/// The Summary tab, described once: what it says, what can be pressed, and what each control does.
extension DevicePage {
    public var summary: PageSpec {
        var blocks: [PageBlock] = [.header(header)]
        switch device.supportLevel {
        case .unsupported:
            blocks.append(.banner(id: "unsupported", tone: .red, icon: "xmark.octagon.fill", title: "This iPod isn't supported yet",
                text: "\(device.displayModelName) needs a database signature that iPod Pro Max 1.0 can't produce. iPod Video, iPod nano (1st & 2nd gen), iPod photo, iPod mini, iPod classic and the original click-wheel iPods are fully supported."))
        case .experimental:
            blocks.append(.banner(id: "experimental", tone: .orange, icon: "flask.fill", title: "Experimental support",
                text: device.generation == .unknown
                    ? "iPod Pro Max couldn't identify this model from its SysInfo file. Syncing should work for classic click-wheel iPods, but album art may not display."
                    : "\(device.displayModelName) uses a signed database. iPod Pro Max signs it, but this model hasn't been verified yet. Keep a backup of anything important on the iPod."))
        default: break
        }
        blocks += [.storage(storage), syncStatus, .card(id: "options", title: "Sync Options", rows: optionRows, enabled: options != nil), buttons]
        return PageSpec(blocks: blocks)
    }

    private var header: PageHeader {
        PageHeader(volumePath: device.mountPoint.path, name: nameEdit.shown, renamable: true,
                   subtitle: [device.displayModelName, device.capacityLabel].compactMap { $0 }.joined(separator: " · "),
                   details: [device.serialNumber.map { PageDetail(text: "Serial \($0)") },
                             device.isSimulated ? PageDetail(icon: "folder", text: "Simulated iPod folder") : nil,
                             PageDetail(text: "Never synced with iPod Pro Max")].compactMap { $0 },
                   device: device, nameRules: nameRules)
    }

    // MARK: Storage

    private var storage: PageStorage {
        func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
        let contents = contents
        let stats = contents?.stats ?? IPodDevice.VolumeStats(total: 0, free: 0)
        // Music and podcasts always show; the rest only when the iPod has some.
        let kinds: [(tone: PageTone, name: String, bytes: Int64, detail: String?, always: Bool)] = [
            (.accent, "Music", contents?.musicBytes ?? 0, contents.map { "\($0.songs) songs" }, true),
            (.purple, "Podcasts", contents?.podcastBytes ?? 0, contents.map { "\($0.podcasts) episodes" }, true),
            (.orange, "Videos", contents?.videoBytes ?? 0, contents.map { "\($0.videos)" }, false),
            (.pink, "Audiobooks", contents?.audiobookBytes ?? 0, contents.map { "\($0.audiobooks)" }, false),
            (.green, "Photos", contents?.photoBytes ?? 0, contents.map { "\($0.photos)" }, false),
        ]
        let known = kinds.reduce(0) { $0 + $1.bytes }
        let other = max(stats.used, known) - known
        return PageStorage(
            total: stats.total,
            segments: kinds.map { .init(tone: $0.tone, bytes: $0.bytes) } + [.init(tone: .gray, bytes: other)],
            legend: kinds.filter { $0.always || $0.bytes > 0 }.map { .init(tone: $0.tone, name: $0.name, value: size($0.bytes), detail: $0.detail) }
                + [.init(tone: .gray, name: "Other", value: size(other)), .init(tone: .free, name: "Free", value: size(stats.free))],
            totalLabel: stats.total > 0 ? "\(size(stats.total)) total" : nil,
            warning: contents?.readError)
    }

    // MARK: Sync

    private var syncStatus: PageBlock {
        let selection = isManual ? "Selection: Manual (new songs stay unchecked)" : "Selection: Automatic (all songs)"
        return .status(id: "sync", title: isBusy ? "Syncing…" : "Ready to sync", text: plan + "\n" + selection, button: PageButton(
            id: "sync", title: isBusy ? "Syncing…" : "Sync", icon: "arrow.triangle.2.circlepath",
            enabled: canDelete && device.supportLevel != .unsupported && options != nil, prominent: true,
            help: isBusy ? "Synchronization in progress (use the player LCD to cancel)." : "Synchronize this iPod according to your checked songs and options."))
    }

    /// "120 of 300 songs, photos from your whole library, 4 playlists".
    private var plan: String {
        let songs = session.library?.allRows ?? [], selection = SyncSelectionController.shared
        let selected = selection.activeDevice == device ? songs.reduce(0) { $0 + (selection.isIncluded(trackID: $1.id) ? 1 : 0) } : songs.count
        var parts = ["\(selected) of \(songs.count) song\(songs.count == 1 ? "" : "s")"]
        let options = options ?? DeviceOptions()
        if options.syncPhotos, device.generation.supportsPhotos { parts.append("photos from your whole library") }
        let playlists = options.syncAllMusic ? session.library?.playlists.count ?? 0 : options.selectedPlaylistIDs.count
        if playlists > 0 { parts.append("\(playlists) playlist\(playlists == 1 ? "" : "s")") }
        return parts.joined(separator: ", ")
    }

    private var optionRows: [PageRow] {
        let options = options ?? DeviceOptions(), rules = options.tagRules ?? .repriseOS
        var rows: [PageRow] = [.choice(id: "music", label: "Music:", options: ["Entire library", "Selected playlists"],
                                       selected: options.syncAllMusic ? 0 : 1, style: .radio)]
        if !options.syncAllMusic {
            let playlists = session.library?.playlists ?? []
            if playlists.isEmpty { rows.append(.caption(id: "no-playlists", text: "No playlists yet. Create one from the Music view.", indent: true)) }
            let chosen = Set(options.selectedPlaylistIDs)
            rows += playlists.map { .toggle(id: "playlist:" + $0.id, title: $0.name, isOn: chosen.contains($0.id), indent: true) }
        }
        rows.append(.divider(id: "d1"))
        rows.append(.toggle(id: "syncPodcasts", title: "Sync podcasts", isOn: options.syncPodcasts, enabled: device.supportsPodcasts))
        if !device.supportsPodcasts { rows.append(.caption(id: "no-podcasts", text: "This iPod's firmware has no Podcasts menu.")) }
        rows.append(.toggle(id: "syncVideos", title: "Sync videos", isOn: options.syncVideos))
        rows.append(.toggle(id: "syncAudiobooks", title: "Sync audiobooks", isOn: options.syncAudiobooks))
        rows.append(.toggle(id: "syncPhotos", title: "Sync photos", isOn: options.syncPhotos, enabled: device.generation.supportsPhotos))
        if !device.generation.supportsPhotos { rows.append(.caption(id: "no-photos", text: "This iPod has no color screen for photos.")) }
        rows.append(.toggle(id: "removeUnknownTracks", title: "Remove songs that aren't in this library", isOn: options.removeUnknownTracks))
        rows.append(.caption(id: "remove-caption", text: "When on, songs that were put on the iPod by iTunes or another Mac are deleted during sync so the iPod mirrors this library. Turn it off to keep them."))
        rows.append(.divider(id: "d2"))
        rows.append(.toggle(id: "albumArtistGrouping", title: "Use Album Artist for Grouping", isOn: options.useAlbumArtistForGrouping))
        rows.append(.caption(id: "grouping-caption", text: "Replaces the Artist tag with Album Artist on this iPod so albums stay grouped in the Artists view. Your library files are not modified."))
        rows.append(.divider(id: "d3"))
        rows.append(.choice(id: "firmware", label: "", options: DeviceTagRules.Firmware.allCases.map(\.title),
                            selected: DeviceTagRules.Firmware.allCases.firstIndex(of: rules.firmware) ?? 0, style: .menu))
        rows += DeviceTagRules.Option.allCases.map {
            .toggle(id: "rule:" + $0.rawValue, title: $0.title, isOn: rules[keyPath: $0.keyPath], enabled: $0.isEnabled(in: rules))
        }
        rows.append(.caption(id: "firmware-caption", text: DeviceTagRules.firmwareCaption))
        return rows
    }

    private var buttons: PageBlock {
        #if os(macOS)
        let fileManager = "Finder"
        #elseif os(Windows)
        let fileManager = "Explorer"
        #else
        let fileManager = "Files"
        #endif
        return .buttons(id: "actions", leading: [
            PageButton(id: "eject", title: device.isSimulated ? "Detach Folder" : "Eject", icon: "eject", enabled: !isBusy),
            PageButton(id: "import", title: "Import Songs from iPod…", icon: "square.and.arrow.down", enabled: canImport),
            PageButton(id: "reveal", title: "Show in \(fileManager)", icon: "folder"),
        ], trailing: (isManual ? [PageButton(id: "automatic", title: "Switch to Automatic…", enabled: !isBusy)] : [])
            + [PageButton(id: "forget", title: "Forget iPod", enabled: false)])
    }

    // MARK: What the user does

    /// What was done on the summary, whichever OS drew it. Only "reveal" is the view's own.
    public func handle(_ event: PageEvent) {
        switch event {
        case .renamed(let name): rename(name)
        case .pressed(let id): press(id)
        case .chose("music", let index): change { $0.syncAllMusic = index == 0 }
        case .chose("firmware", let index):
            guard DeviceTagRules.Firmware.allCases.indices.contains(index) else { return }
            let firmware = DeviceTagRules.Firmware.allCases[index]
            change { if ($0.tagRules ?? .repriseOS).firmware != firmware { $0.tagRules = .preset(firmware) } }
        case .chose: break
        case .toggled(let id, let on): change { Self.toggle(id, on, in: &$0) }
        }
    }

    private func press(_ id: String) {
        switch id {
        case "eject": eject()
        case "sync": sync()
        case "import": importSongs()
        case "automatic": selectAutomatically()
        default: break
        }
    }

    private static func toggle(_ id: String, _ on: Bool, in options: inout DeviceOptions) {
        switch id {
        case "syncPodcasts": options.syncPodcasts = on
        case "syncVideos": options.syncVideos = on
        case "syncAudiobooks": options.syncAudiobooks = on
        case "syncPhotos": options.syncPhotos = on
        case "removeUnknownTracks": options.removeUnknownTracks = on
        case "albumArtistGrouping": options.useAlbumArtistForGrouping = on
        case _ where id.hasPrefix("playlist:"):
            var chosen = Set(options.selectedPlaylistIDs)
            let playlist = String(id.dropFirst("playlist:".count))
            if on { chosen.insert(playlist) } else { chosen.remove(playlist) }
            options.selectedPlaylistIDs = chosen.sorted()
        case _ where id.hasPrefix("rule:"):
            guard let option = DeviceTagRules.Option(rawValue: String(id.dropFirst("rule:".count))) else { return }
            var rules = options.tagRules ?? .repriseOS
            rules[keyPath: option.keyPath] = on
            options.tagRules = rules
        default: break
        }
    }
}
