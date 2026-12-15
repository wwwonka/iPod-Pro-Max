#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import Foundation
import SwiftCrossUI

// The master group list: a native, virtualized list on each platform, like the track table.
// SwiftCrossUI's List made a view per item and asked for the height of all of them, which
// became the window's minimum height: switching modes resized the window to over 1,200 pt and
// kept it there.

    private func makeDisplayedGroups(_ groups: [NamedGroup], showsAll: Bool) -> [NamedGroup] {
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

    struct GroupList: NSViewRepresentable {
        var groups: [NamedGroup]
        var tracksByGroup: [String: [TrackRow]]
        var showsAllEntry = false
        var showsSyncCheckboxes = false
        var multipleSelection = true
        var artworkFolder: URL? = nil
        var playlists: [PlaylistInfo] = []
        var onAddToPlaylist: ([String], String) -> Void = { _, _ in }
        /// Set when the groups support a custom photo (menu, or a picture dropped on it).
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
            table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("group")))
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
            coordinator.tracksByGroup = tracksByGroup
            coordinator.artworkFolder = artworkFolder
            coordinator.onPlay = onPlay
            coordinator.playlists = playlists
            coordinator.onAddToPlaylist = onAddToPlaylist
            coordinator.onChoosePhoto = onChoosePhoto
            if !coordinator.sourceGroups.sameStorage(as: groups) || coordinator.showsAllEntry != showsAllEntry {
                coordinator.sourceGroups = groups
                coordinator.showsAllEntry = showsAllEntry
                coordinator.groups = makeDisplayedGroups(groups, showsAll: showsAllEntry)
                // Photos arrive while a group is selected: reloading must not look like the user deselecting it.
                coordinator.isSyncing = true
                table.reloadData()
                coordinator.isSyncing = false
            }
            let indexes = IndexSet(coordinator.groups.indices.filter { selection.contains(coordinator.groups[$0].id) })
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
                if selectedRowIndexes.count == 1, let selected = selectedRowIndexes.first, coordinator.groups.indices.contains(selected) {
                    single = coordinator.groups[selected]
                }
                let title = single.map { $0.isAllEntry ? "All Artists" : ($0.displayName ?? $0.id) }
                let photoGroup = (coordinator.onChoosePhoto != nil && single?.isAllEntry == false) ? single?.id : nil
                return rowMenu.make(
                    songs: tracks,
                    playlists: SongMenu.playlistChoices(coordinator.playlists),
                    artworkFolder: coordinator.artworkFolder,
                    context: .artistSelection(title: title, canChoosePhoto: photoGroup != nil),
                    actions: .init(
                        shuffle: { [weak self] rows in
                            guard let c = self?.coordinator else { return }
                            shuffleTracks(rows, onPlay: c.onPlay)
                        },
                        addToPlaylist: { [weak self] ids, id in
                            self?.coordinator?.onAddToPlaylist(ids, id)
                        },
                        choosePhoto: { [weak self] in
                            if let photoGroup { self?.coordinator?.onChoosePhoto?(photoGroup) }
                        }
                    )
                )
            }
            private let rowMenu = SongRowMenu()
        }

        final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
            var sourceGroups: [NamedGroup] = []
            var showsAllEntry = false
            var showsSyncCheckboxes = false
            var groups: [NamedGroup] = []
            var tracksByGroup: [String: [TrackRow]] = [:]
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
                let selectedGroups = rowIndices.compactMap { row -> [TrackRow]? in
                    guard groups.indices.contains(row) else { return nil }
                    let group = groups[row]
                    if group.isAllEntry {
                        return groups.filter { !$0.isAllEntry }.flatMap { tracksByGroup[$0.id] ?? [] }
                    }
                    return tracksByGroup[group.id]
                }
                return TrackInfoSelection.songs(selectedGroups)
            }

            @MainActor @objc func doubleClickedRow(_ sender: NSTableView) {
                let row = sender.clickedRow
                guard row >= 0 else { return }
                let rows = tracks(for: IndexSet(integer: row))
                playTracksInOrder(rows, onPlay: onPlay)
            }
            func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
                guard groups.indices.contains(row), !groups[row].isAllEntry else { return nil }
                if dragPayload == nil {
                    let indexes = tableView.selectedRowIndexes.contains(row) ? tableView.selectedRowIndexes : IndexSet(integer: row)
                    let ids = indexes.flatMap { index in
                        guard groups.indices.contains(index), !groups[index].isAllEntry else { return [TrackRow]() }
                        return tracksByGroup[groups[index].id] ?? []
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

            private static let rowViewID = NSUserInterfaceItemIdentifier("groupRow")
            func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
                let rowView = (tableView.makeView(withIdentifier: Self.rowViewID, owner: nil) as? RoundedTrackRowView) ?? {
                    let v = RoundedTrackRowView()
                    v.identifier = Self.rowViewID
                    return v
                }()
                rowView.fillsFullRow = true
                return rowView
            }

            func numberOfRows(in tableView: NSTableView) -> Int { groups.count }

            func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
                let id = NSUserInterfaceItemIdentifier("groupCell")
                let cell = tableView.makeView(withIdentifier: id, owner: nil) as? GroupCell ?? GroupCell(id: id)
                cell.showGroup(groups[row])
                let group = groups[row]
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
                    (rowView.view(atColumn: 0) as? GroupCell)?.separatorHidden = separatorHidden(row, in: table)
                }
            }

            func tableViewSelectionDidChange(_ notification: Notification) {
                if let table = notification.object as? NSTableView { Self.updateSeparators(in: table) }
                guard !isSyncing, let table = notification.object as? NSTableView else { return }
                var rows = table.selectedRowIndexes
                if rows.count > 1, groups.first?.isAllEntry == true, rows.contains(0) {
                    isSyncing = true
                    if lastSelectedIDs.contains(NamedGroup.allArtistsID) {
                        rows.remove(0)
                    } else {
                        rows = IndexSet(integer: 0)
                    }
                    table.selectRowIndexes(rows, byExtendingSelection: false)
                    isSyncing = false
                }
                let next = Set(rows.compactMap { groups.indices.contains($0) ? groups[$0].id : nil })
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

        /// True aspect-fill circle avatar: either cropped photo, gray mic disc, or stand mic for the all-items entry.
        final class GroupAvatarView: ImageDropView {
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

            func showAllEntry() {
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

        /// A round cover (or all-items symbol) and the group's name, with an optional subtitle.
        final class GroupCell: NSTableCellView {
            let avatar = GroupAvatarView()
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

            func showGroup(_ group: NamedGroup) {
                let sameGroup = groupID == group.id
                groupID = group.id
                name.stringValue = group.displayName ?? group.id
                if let subtitle = group.subtitle, !subtitle.isEmpty {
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
                if group.isAllEntry {
                    photoURL = nil
                    hasConfiguredPhoto = false
                    photoTask?.cancel()
                    avatar.showAllEntry()
                } else {
                    showPhoto(group.photo, fade: sameGroup)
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
