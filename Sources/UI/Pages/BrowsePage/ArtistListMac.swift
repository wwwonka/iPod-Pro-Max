#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import Foundation
import SwiftCrossUI

// The "By Artist" list: a native, virtualized list on each platform, like the track table.
// SwiftCrossUI's List made a view per artist and asked for the height of all of them, which
// became the window's minimum height: switching modes resized the window to over 1,200 pt and
// kept it there.

    private func makeDisplayedArtists(_ groups: [NamedGroup], showsAll: Bool) -> [NamedGroup] {
        guard showsAll, !groups.isEmpty else { return groups }
        let all = NamedGroup(
            id: NamedGroup.allArtistsID,
            count: groups.reduce(0) { $0 + $1.count },
            albumCount: groups.reduce(0) { $0 + $1.albumCount },
            displayName: "All Artists",
            isAllEntry: true
        )
        return [all] + groups
    }

    struct ArtistList: NSViewRepresentable {
        var artists: [NamedGroup]
        var tracksByArtist: [String: [TrackRow]]
        var showsAllArtists = false
        var showsSyncCheckboxes = false
        var multipleSelection = true
        var artworkFolder: URL? = nil
        var playlists: [PlaylistInfo] = []
        var onAddToPlaylist: ([String], String) -> Void = { _, _ in }
        /// Set when the groups are artists: their photo can be changed (menu, or a picture dropped on it).
        var onChoosePhoto: ((String) -> Void)? = nil
        var onPlay: (TrackRow, [TrackRow]) -> Void = { _, _ in }
        @Binding var selection: Set<String>

        func makeCoordinator() -> Coordinator { Coordinator() }

        func makeNSView(context: Context) -> UnderToolbarHost {
            let table = GroupTable()
            table.coordinator = context.coordinator
            if #available(macOS 11, *) { table.style = .plain }
            table.headerView = nil
            table.backgroundColor = .clear
            table.usesAlternatingRowBackgroundColors = false
            table.wantsLayer = true
            table.rowHeight = 46
            table.allowsMultipleSelection = multipleSelection
            table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("artist")))
            table.dataSource = context.coordinator
            table.delegate = context.coordinator
            table.target = context.coordinator
            table.doubleAction = #selector(Coordinator.doubleClickedRow(_:))
            table.setDraggingSourceOperationMask(.copy, forLocal: true)
            table.registerForDraggedTypes([.fileURL])
            let scroll = NSScrollView()
            scroll.documentView = table
            scroll.hasVerticalScroller = true
            scroll.drawsBackground = false
            scroll.contentView.drawsBackground = false
            let host = UnderToolbarHost(scroll)
            host.restingTopPadding = 5
            let backdrop = FrostedSurface(tier: .elevatedContent)
            backdrop.autoresizingMask = [.width, .height]
            backdrop.frame = host.bounds
            host.addSubview(backdrop, positioned: .below, relativeTo: scroll)
            return host
        }

        func updateNSView(_ host: UnderToolbarHost, context: Context) {
            let scroll = host.scroll
            host.refresh()
            guard let table = scroll.documentView as? NSTableView else { return }
            let coordinator = context.coordinator
            coordinator.onSelect = { selection = $0 }
            coordinator.showsSyncCheckboxes = showsSyncCheckboxes
            coordinator.tracksByArtist = tracksByArtist
            coordinator.artworkFolder = artworkFolder
            coordinator.onPlay = onPlay
            coordinator.playlists = playlists
            coordinator.onAddToPlaylist = onAddToPlaylist
            coordinator.onChoosePhoto = onChoosePhoto
            if !coordinator.sourceArtists.sameStorage(as: artists) || coordinator.showsAllArtists != showsAllArtists {
                coordinator.sourceArtists = artists
                coordinator.showsAllArtists = showsAllArtists
                coordinator.artists = makeDisplayedArtists(artists, showsAll: showsAllArtists)
                // Photos arrive while an artist is selected: reloading must not look like the user deselecting it.
                coordinator.isSyncing = true
                table.reloadData()
                coordinator.isSyncing = false
            }
            let indexes = IndexSet(coordinator.artists.indices.filter { selection.contains(coordinator.artists[$0].id) })
            if table.selectedRowIndexes != indexes {
                coordinator.isSyncing = true
                table.selectRowIndexes(indexes, byExtendingSelection: false)
                coordinator.lastSelectedIDs = selection
                coordinator.isSyncing = false
            }
        }

        func sizeThatFits(_ proposal: ProposedViewSize, nsView: UnderToolbarHost, context: Context) -> ViewSize {
            ViewSize(proposal.width ?? 250, proposal.height ?? 400)
        }

        /// The group list: Track Info edits every song of the selected groups.
        final class GroupTable: NSTableView {
        let imageDrop = ImageDropRouter()
        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            imageDrop.update(sender, in: self) ?? super.draggingEntered(sender)
        }
        override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
            imageDrop.update(sender, in: self) ?? super.draggingUpdated(sender)
        }
        override func draggingExited(_ sender: NSDraggingInfo?) { imageDrop.clear(); super.draggingExited(sender) }
        override func draggingEnded(_ sender: NSDraggingInfo) { imageDrop.clear(); super.draggingEnded(sender) }
        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            imageDrop.perform(sender) || super.performDragOperation(sender)
        }

            override var isOpaque: Bool { false }
            override func drawBackground(inClipRect clipRect: NSRect) {}
            weak var coordinator: Coordinator?

            func selectedSongs() -> [TrackRow] {
                coordinator?.tracks(for: selectedRowIndexes) ?? []
            }
            override func becomeFirstResponder() -> Bool {
                TrackInfoCommand.register { [weak self] in self?.selectedSongs() ?? [] }
                return super.becomeFirstResponder()
            }
            override func keyDown(with event: NSEvent) {
                if TrackInfoCommand.handle(event, selectedSongs) { return }
                super.keyDown(with: event)
            }
            override func menu(for event: NSEvent) -> NSMenu? {
                guard let coordinator else { return nil }
                let row = self.row(at: convert(event.locationInWindow, from: nil))
                guard row >= 0 else { return nil }
                if !selectedRowIndexes.contains(row) { selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) }
                let tracks = selectedSongs()
                var single: NamedGroup?
                if selectedRowIndexes.count == 1, let selected = selectedRowIndexes.first, coordinator.artists.indices.contains(selected) {
                    single = coordinator.artists[selected]
                }
                let title = single.map { $0.isAllEntry ? "All Artists" : ($0.displayName ?? $0.id) }
                menuSongs = tracks
                // Apple Music's artist menu, with the actions this app has.
                let menu = NSMenu()
                let usable = coordinator.playlists.filter { !$0.isFolder }
                if !usable.isEmpty, !tracks.isEmpty {
                    let parent = NSMenuItem(title: "Add to Playlist", action: nil, keyEquivalent: "")
                    let choices = NSMenu()
                    for playlist in usable {
                        let item = NSMenuItem(title: playlist.name, action: #selector(addToPlaylist(_:)), keyEquivalent: "")
                        item.representedObject = playlist.id
                        item.target = self
                        choices.addItem(item)
                    }
                    parent.submenu = choices
                    menu.addItem(parent)
                    menu.addItem(.separator())
                }
                if tracks.contains(where: { $0.path != nil }) {
                    let suffix = title.map { " \"\($0)\"" } ?? ""
                    for (label, action) in [("Shuffle\(suffix)", #selector(shuffleSongs)), ("Play Next", #selector(playNext)), ("Add to Queue", #selector(addToQueue))] {
                        let item = NSMenuItem(title: label, action: action, keyEquivalent: ""); item.target = self; menu.addItem(item)
                    }
                }
                let info = TrackInfoCommand.menuItem(for: tracks)
                let photoArtist = (coordinator.onChoosePhoto != nil && single?.isAllEntry == false) ? single?.id : nil
                if info != nil || photoArtist != nil {
                    if !menu.items.isEmpty { menu.addItem(.separator()) }
                    if let info { menu.addItem(info) }
                    if let photoArtist {
                        let item = NSMenuItem(title: "Change Artist Photo…", action: #selector(choosePhoto(_:)), keyEquivalent: "")
                        item.representedObject = photoArtist
                        item.target = self
                        menu.addItem(item)
                    }
                }
                return menu.items.isEmpty ? nil : menu
            }
            private var menuSongs: [TrackRow] = []
            @objc private func addToPlaylist(_ sender: NSMenuItem) {
                guard let coordinator, let id = sender.representedObject as? String, !menuSongs.isEmpty else { return }
                coordinator.onAddToPlaylist(menuSongs.map(\.id), id)
            }
            @objc private func shuffleSongs() {
                guard let coordinator else { return }
                shuffleTracks(menuSongs, artworkFolder: coordinator.artworkFolder, onPlay: coordinator.onPlay)
            }
            @objc private func playNext() { enqueue(next: true) }
            @objc private func addToQueue() { enqueue(next: false) }
            private func enqueue(next: Bool) {
                PlaybackController.shared.artworkFolder = coordinator?.artworkFolder
                PlaybackController.shared.enqueue(menuSongs.filter { $0.path != nil }, next: next)
            }
            @objc private func choosePhoto(_ sender: NSMenuItem) {
                guard let artist = sender.representedObject as? String else { return }
                coordinator?.onChoosePhoto?(artist)
            }
        }

        final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
            var sourceArtists: [NamedGroup] = []
            var showsAllArtists = false
            var showsSyncCheckboxes = false
            var artists: [NamedGroup] = []
            var tracksByArtist: [String: [TrackRow]] = [:]
            var artworkFolder: URL?
            var onPlay: (TrackRow, [TrackRow]) -> Void = { _, _ in }
            var playlists: [PlaylistInfo] = []
            var onAddToPlaylist: ([String], String) -> Void = { _, _ in }
            var onChoosePhoto: ((String) -> Void)?
            var onSelect: (Set<String>) -> Void = { _ in }
            var isSyncing = false
            var lastSelectedIDs: Set<String> = []
            private var dragPayload: String?

            func tracks(for rowIndices: IndexSet) -> [TrackRow] {
                let groups = rowIndices.compactMap { row -> [TrackRow]? in
                    guard artists.indices.contains(row) else { return nil }
                    let group = artists[row]
                    if group.isAllEntry {
                        return artists.filter { !$0.isAllEntry }.flatMap { tracksByArtist[$0.id] ?? [] }
                    }
                    return tracksByArtist[group.id]
                }
                return TrackInfoSelection.songs(groups)
            }

            @MainActor @objc func doubleClickedRow(_ sender: NSTableView) {
                let row = sender.clickedRow
                guard row >= 0 else { return }
                let rows = tracks(for: IndexSet(integer: row))
                playTracksInOrder(rows, artworkFolder: artworkFolder, onPlay: onPlay)
            }
            func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
                guard artists.indices.contains(row), !artists[row].isAllEntry else { return nil }
                if dragPayload == nil {
                    let indexes = tableView.selectedRowIndexes.contains(row) ? tableView.selectedRowIndexes : IndexSet(integer: row)
                    let ids = indexes.flatMap { index in
                        guard artists.indices.contains(index), !artists[index].isAllEntry else { return [TrackRow]() }
                        return tracksByArtist[artists[index].id] ?? []
                    }.map(\.id)
                    dragPayload = TrackDrag.begin(ids)
                }
                guard let dragPayload else { return nil }
                let item = NSPasteboardItem()
                item.setString(dragPayload, forType: .string)
                return item
            }
            func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
                dragPayload = nil
                TrackDrag.end()
            }

            private static let rowViewID = NSUserInterfaceItemIdentifier("artistRow")
            func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
                let rowView = (tableView.makeView(withIdentifier: Self.rowViewID, owner: nil) as? RoundedTrackRowView) ?? {
                    let v = RoundedTrackRowView()
                    v.identifier = Self.rowViewID
                    return v
                }()
                rowView.fillsFullRow = true
                return rowView
            }

            func numberOfRows(in tableView: NSTableView) -> Int { artists.count }

            func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
                let id = NSUserInterfaceItemIdentifier("artistCell")
                let cell = tableView.makeView(withIdentifier: id, owner: nil) as? ArtistCell ?? ArtistCell(id: id)
                cell.showGroup(artists[row])
                let group = artists[row]
                cell.avatar.onImageDrop = (onChoosePhoto == nil || group.isAllEntry) ? nil : { [weak cell] file in
                    ImageDrop.setArtistPhoto(file, artist: group.id) { image in
                        guard let cell, cell.showsGroup(group.id) else { return }
                        cell.avatar.showPhoto(image, fade: true)
                    }
                }
                cell.separatorHidden = Self.separatorHidden(row, in: tableView)
                return cell
            }

            /// A row's rule is its lower edge: a selected row covers it, and the one above it.
            static func separatorHidden(_ row: Int, in table: NSTableView) -> Bool {
                let selected = table.selectedRowIndexes
                return selected.contains(row) || selected.contains(row + 1)
            }
            static func updateSeparators(in table: NSTableView) {
                table.enumerateAvailableRowViews { rowView, row in
                    (rowView.view(atColumn: 0) as? ArtistCell)?.separatorHidden = separatorHidden(row, in: table)
                }
            }

            func tableViewSelectionDidChange(_ notification: Notification) {
                if let table = notification.object as? NSTableView { Self.updateSeparators(in: table) }
                guard !isSyncing, let table = notification.object as? NSTableView else { return }
                var rows = table.selectedRowIndexes
                if rows.count > 1, artists.first?.isAllEntry == true, rows.contains(0) {
                    isSyncing = true
                    if lastSelectedIDs.contains(NamedGroup.allArtistsID) {
                        rows.remove(0)
                    } else {
                        rows = IndexSet(integer: 0)
                    }
                    table.selectRowIndexes(rows, byExtendingSelection: false)
                    isSyncing = false
                }
                let next = Set(rows.compactMap { artists.indices.contains($0) ? artists[$0].id : nil })
                lastSelectedIDs = next
                onSelect(next)
            }
        }

        /// A hairline that fades out at both ends instead of stopping square.
        final class FadedRule: NSView {
            private let gradient = CAGradientLayer()
            override init(frame: NSRect) {
                super.init(frame: frame)
                wantsLayer = true
                gradient.startPoint = CGPoint(x: 0, y: 0.5)
                gradient.endPoint = CGPoint(x: 1, y: 0.5)
                gradient.locations = [0, 0.22, 0.78, 1]
                layer?.addSublayer(gradient)
                updateColors()
            }
            required init?(coder: NSCoder) { fatalError() }
            override func hitTest(_ point: NSPoint) -> NSView? { nil }
            override func viewDidChangeEffectiveAppearance() {
                super.viewDidChangeEffectiveAppearance()
                updateColors()
            }
            private func updateColors() {
                let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                let color = (dark ? NSColor.white : NSColor.black).withAlphaComponent(dark ? 0.10 : 0.08).cgColor
                let clear = color.copy(alpha: 0) ?? NSColor.clear.cgColor
                gradient.colors = [clear, color, color, clear]
            }
            override func layout() {
                super.layout()
                CATransaction.begin(); CATransaction.setDisableActions(true)
                gradient.frame = bounds
                CATransaction.commit()
            }
        }

        /// True aspect-fill circle avatar: either cropped photo, gray mic disc, or stand mic for "All Artists".
        final class ArtistAvatarView: ImageDropView {
            private static let allSymbol: NSImage? = {
                guard #available(macOS 11, *) else { return nil }
                return (NSImage(systemSymbolName: "microphone.dynamic.on.stand", accessibilityDescription: "All Artists")
                    ?? NSImage(systemSymbolName: "music.mic", accessibilityDescription: "All Artists"))?
                    .withSymbolConfiguration(.init(pointSize: 20, weight: .regular))
            }()
            private static let fallbackSymbol: NSImage? = {
                guard #available(macOS 11, *) else { return nil }
                return NSImage(systemSymbolName: "music.mic", accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(pointSize: 14, weight: .regular))
            }()

            private let photoLayer = CALayer()
            private let glyph = NSImageView()
            private var isAll = false
            private var hasImage = false
            var emphasized = false { didSet { if emphasized != oldValue { updateAppearance() } } }

            override init(frame frameRect: NSRect) {
                super.init(frame: frameRect)
                wantsLayer = true
                layer?.masksToBounds = true
                if #available(macOS 10.15, *) { layer?.cornerCurve = .circular }
                photoLayer.contentsGravity = .resizeAspectFill
                photoLayer.masksToBounds = true
                if #available(macOS 10.15, *) { photoLayer.cornerCurve = .circular }
                layer?.addSublayer(photoLayer)
                glyph.image = Self.fallbackSymbol
                glyph.imageScaling = .scaleNone
                glyph.translatesAutoresizingMaskIntoConstraints = false
                addSubview(glyph)
                NSLayoutConstraint.activate([
                    glyph.centerXAnchor.constraint(equalTo: centerXAnchor),
                    glyph.centerYAnchor.constraint(equalTo: centerYAnchor),
                ])
                updateAppearance()
            }
            required init?(coder: NSCoder) { fatalError() }

            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                updateAppearance()
            }

            override func layout() {
                super.layout()
                let radius = min(bounds.width, bounds.height) / 2
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer?.cornerRadius = radius
                photoLayer.frame = bounds
                photoLayer.cornerRadius = radius
                photoLayer.contentsScale = window?.backingScaleFactor ?? 2
                CATransaction.commit()
            }

            func showAllArtists() {
                isAll = true
                hasImage = false
                CATransaction.begin(); CATransaction.setDisableActions(true)
                photoLayer.contents = nil
                CATransaction.commit()
                glyph.image = Self.allSymbol
                glyph.isHidden = false
                updateAppearance()
            }

            func showPhoto(_ image: NSImage?, fade: Bool = false) {
                if fade { ImageDrop.crossfade(photoLayer) }
                isAll = false
                let cg = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                hasImage = (cg != nil)
                CATransaction.begin(); CATransaction.setDisableActions(true)
                photoLayer.contentsScale = window?.backingScaleFactor ?? 2
                photoLayer.contents = cg
                CATransaction.commit()
                if cg != nil {
                    glyph.isHidden = true
                } else {
                    glyph.image = Self.fallbackSymbol
                    glyph.isHidden = false
                }
                updateAppearance()
            }

            override func viewDidChangeEffectiveAppearance() {
                super.viewDidChangeEffectiveAppearance()
                updateAppearance()
            }

            private func updateAppearance() {
                let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                CATransaction.begin(); CATransaction.setDisableActions(true)
                if isAll || hasImage {
                    layer?.backgroundColor = nil
                } else {
                    layer?.backgroundColor = AlbumArtwork.placeholderBackgroundColor(dark: dark).cgColor
                }
                CATransaction.commit()
                if isAll {
                    glyph.contentTintColor = emphasized ? .alternateSelectedControlTextColor : .labelColor
                } else if !hasImage {
                    glyph.contentTintColor = emphasized ? .alternateSelectedControlTextColor : AlbumArtwork.placeholderGlyphColor(dark: dark)
                }
            }
        }

        /// A round cover (or "All Artists" symbol) and the artist's name. Podcasts show an optional subtitle.
        final class ArtistCell: NSTableCellView {
            let avatar = ArtistAvatarView()
            let name = NSTextField(labelWithString: "")
            let count = NSTextField(labelWithString: "")
            private let separator = FadedRule()
            var separatorHidden = false { didSet { separator.isHidden = separatorHidden } }
            private var photoURL: URL?
            private var hasConfiguredPhoto = false
            private var groupID: String?
            func showsGroup(_ id: String) -> Bool { groupID == id }
            private var photoTask: Task<Void, Never>?
            private var nameCenterY: NSLayoutConstraint!
            private var nameAboveSubtitle: NSLayoutConstraint!

            override var backgroundStyle: NSView.BackgroundStyle {
                didSet { avatar.emphasized = backgroundStyle == .emphasized }
            }

            func showGroup(_ artist: NamedGroup) {
                let sameGroup = groupID == artist.id
                groupID = artist.id
                name.stringValue = artist.displayName ?? artist.id
                if let subtitle = artist.subtitle, !subtitle.isEmpty {
                    count.stringValue = subtitle
                    count.isHidden = false
                    nameCenterY.isActive = false
                    nameAboveSubtitle.isActive = true
                } else {
                    count.stringValue = ""
                    count.isHidden = true
                    nameAboveSubtitle.isActive = false
                    nameCenterY.isActive = true
                }
                if artist.isAllEntry {
                    photoURL = nil
                    hasConfiguredPhoto = false
                    photoTask?.cancel()
                    avatar.showAllArtists()
                } else {
                    showPhoto(artist.photo, fade: sameGroup)
                }
            }

            func showPhoto(_ url: URL?, fade: Bool = false) {
                guard !hasConfiguredPhoto || photoURL != url else { return }
                // The same artist with a new photo: the old one stays until the new one fades in.
                let replacing = fade && hasConfiguredPhoto && photoURL != nil && url != nil
                hasConfiguredPhoto = true
                photoURL = url
                photoTask?.cancel()
                let cached = url.flatMap { ThumbnailStore.shared.cached($0, pixels: 72) }
                if cached != nil || !replacing { avatar.showPhoto(cached, fade: replacing) }
                guard let url, cached == nil else { return }
                photoTask = Task { [weak self] in
                    let image = await ThumbnailStore.shared.image(url, pixels: 72)
                    guard !Task.isCancelled, self?.photoURL == url else { return }
                    self?.avatar.showPhoto(image, fade: replacing)
                }
            }

            init(id: NSUserInterfaceItemIdentifier) {
                super.init(frame: .zero)
                identifier = id
                avatar.translatesAutoresizingMaskIntoConstraints = false
                addSubview(avatar)
                name.lineBreakMode = .byTruncatingTail
                name.font = .systemFont(ofSize: 13)
                count.lineBreakMode = .byTruncatingTail
                count.font = .systemFont(ofSize: 11)
                count.textColor = .secondaryLabelColor
                for field in [name, count] {
                    field.translatesAutoresizingMaskIntoConstraints = false
                    addSubview(field)
                    field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                }
                separator.translatesAutoresizingMaskIntoConstraints = false
                addSubview(separator)
                nameCenterY = name.centerYAnchor.constraint(equalTo: centerYAnchor)
                nameAboveSubtitle = name.bottomAnchor.constraint(equalTo: centerYAnchor, constant: 1)
                NSLayoutConstraint.activate([
                    avatar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
                    avatar.centerYAnchor.constraint(equalTo: centerYAnchor),
                    avatar.widthAnchor.constraint(equalToConstant: 34), avatar.heightAnchor.constraint(equalToConstant: 34),
                    name.leadingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: 10),
                    name.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
                    nameCenterY,
                    count.leadingAnchor.constraint(equalTo: name.leadingAnchor),
                    count.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
                    count.topAnchor.constraint(equalTo: centerYAnchor, constant: 1),
                    separator.leadingAnchor.constraint(equalTo: avatar.leadingAnchor),
                    separator.trailingAnchor.constraint(equalTo: trailingAnchor, constant: 0),
                    separator.bottomAnchor.constraint(equalTo: bottomAnchor),
                    separator.heightAnchor.constraint(equalToConstant: 1),
                ])
            }

            required init?(coder: NSCoder) { fatalError() }
        }
    }
#endif
