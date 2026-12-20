#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import MacTheme
import SwiftCrossUI

extension Sidebar {
    final class Coordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
        var sections: [Node] = []
        private var key: [String] = []
        var media: SidebarItem = .music
        var onSelect: (SidebarItem) -> Void = { _ in }
        var onEject: (SidebarItem) -> Void = { _ in }
        var onAdd: (SidebarItem) -> Void = { _ in }
        var onReorder: (String, [SidebarItem]) -> Void = { _, _ in }
        var onToggleEntry: (String) -> Void = { _ in }
        var hiddenEntries: [String]?
        var onAddMusicFolder: () -> Void = {}
        var onCreatePlaylist: (Bool) -> Void = { _ in }
        var onNewSubscription: () -> Void = {}
        var onImportRemotePlaylists: () -> Void = {}
        var onNewRemotePlaylist: (String) -> Void = { _ in }
        var onRenamePlaylist: (String, String) -> Void = { _, _ in }
        var onDeletePlaylist: (String) -> Void = { _ in }
        var onRefreshSubscription: (String) -> Void = { _ in }
        var onStopSubscription: (String) -> Void = { _ in }
        var onAddTracksToPlaylist: ([String], String) -> Void = { _, _ in }
        var onAddTracksToFavorites: ([String]) -> Void = { _ in }
        var onUnsubscribePlaylist: (String) -> Void = { _ in }
        var onMovePlaylistToFolder: (String, String?, Int?) -> Void = { _, _, _ in }
    var onSendPlaylistToDevice: (String, String) -> Void = { _, _ in }
        var isReordering = false
        var skipNextReload = false
        weak var outline: NSOutlineView?
        var isSyncingSelection = false

        /// A playlist move has already refreshed this outline. Its one-shot exemption
        /// cannot cover a different section, which must replace the swipe preview.
        func needsReload(key newKey: [String], media newMedia: SidebarItem) -> Bool {
            let changedSection = media != newMedia
            guard changedSection || (newKey != key && !isReordering) else { return false }
            key = newKey
            media = newMedia
            defer { skipNextReload = false }
            return changedSection || !skipNextReload
        }

        func findNode(for target: SidebarItem) -> Node? {
            func search(_ nodes: [Node]) -> Node? {
                for n in nodes {
                    if n.item == target { return n }
                    if let found = search(n.children) { return found }
                }
                return nil
            }
            return search(sections)
        }

        @MainActor func showPlaylistsMenu(from button: NSButton, in cell: SidebarCell, includeAddMusicFolder: Bool) {
            cell.keepPlusVisible = true
            let menu = NSMenu()
            for action in SidebarEditing.playlistActions(includeMusicFolder: includeAddMusicFolder) {
                let selector: Selector
                switch action {
                case .addMusicFolder: selector = #selector(menuAddMusicFolder)
                case .separator: menu.addItem(.separator()); continue
                case .newPlaylist: selector = #selector(menuNewPlaylist)
                case .newFolder: selector = #selector(menuNewPlaylistFolder)
                case .newSubscription: selector = #selector(menuNewSubscription)
                case .importFromAccount: selector = #selector(menuImportRemotePlaylists)
                }
                let item = NSMenuItem(title: action.title, action: selector, keyEquivalent: "")
                item.target = self
                menu.addItem(item)
            }
            for command in AppModel.shared.plugins.playlistCommands {
                let item = NSMenuItem(title: command.title, action: #selector(menuNewRemotePlaylist(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = command.pluginID
                menu.addItem(item)
            }
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + SidebarOutlineStyle.addMenuGap), in: button)
            cell.keepPlusVisible = false
            if let window = cell.window {
                let pt = cell.convert(window.mouseLocationOutsideOfEventStream, from: nil)
                if !cell.bounds.contains(pt) {
                    cell.fadePlus(to: 0)
                }
            } else {
                cell.fadePlus(to: 0)
            }
        }
        @objc private func menuAddMusicFolder() { onAddMusicFolder() }
        @objc private func menuNewPlaylist() { onCreatePlaylist(false) }
        @objc private func menuNewPlaylistFolder() { onCreatePlaylist(true) }
        @objc private func menuNewSubscription() { onNewSubscription() }
        @objc private func menuImportRemotePlaylists() { onImportRemotePlaylists() }
        @objc private func menuNewRemotePlaylist(_ sender: NSMenuItem) {
            guard let pluginID = sender.representedObject as? String else { return }
            onNewRemotePlaylist(pluginID)
        }

        @MainActor func refreshFavoriteIcon() {
            let iconName = AppModel.shared.appearance.favoriteIcon == .heart ? "heart" : "star"
            for section in sections {
                for child in section.children where child.item == .favorites {
                    child.icon = iconName
                }
            }
            guard let outline else { return }
            for row in 0..<outline.numberOfRows {
                guard let node = outline.item(atRow: row) as? Node, node.item == .favorites,
                      let cell = outline.view(atColumn: 0, row: row, makeIfNecessary: false) as? SidebarCell else { continue }
                let image = systemSymbol(iconName)
                cell.customIcon = nil
                cell.imageView?.image = image
                cell.updateTint()
                cell.needsDisplay = true
            }
            outline.needsDisplay = true
        }

        @MainActor func commitReorder(group: Node, in outline: NSOutlineView) {
            let items = group.children.compactMap(\.item)
            let selected = outline.selectedRow >= 0 ? (outline.item(atRow: outline.selectedRow) as? Node)?.item : nil
            outline.reloadData()
            outline.expandItem(nil, expandChildren: true)
            if let selected { select(selected, in: outline) }
            onReorder(group.isFolder ? SidebarEditing.playlistsTitle : group.title, items)
        }

        /// Updates `sections` and reloads `outline` synchronously on drop so folder moves feel instant.
        func applyLocalFolderMove(playlistID: String, toFolder folderID: String?, atIndex insertIndex: Int?, in outline: NSOutlineView) {
            guard let playlistsSection = sections.first(where: { $0.title == SidebarEditing.playlistsTitle }) else { return }
            let prevSelected = outline.selectedRow >= 0 ? (outline.item(atRow: outline.selectedRow) as? Node)?.item : nil
            var movedNode: Node?
            if let topIdx = playlistsSection.children.firstIndex(where: {
                if case .playlist(let id) = $0.item { return id == playlistID }
                return false
            }) {
                movedNode = playlistsSection.children.remove(at: topIdx)
            } else {
                for folder in playlistsSection.children where folder.isFolder {
                    if let subIdx = folder.children.firstIndex(where: {
                        if case .playlist(let id) = $0.item { return id == playlistID }
                        return false
                    }) {
                        movedNode = folder.children.remove(at: subIdx)
                        break
                    }
                }
            }
            guard let movedNode else { return }
            NSAnimationContext.beginGrouping()
            NSAnimationContext.current.duration = 0
            if let folderID, let targetFolder = playlistsSection.children.first(where: {
                if case .playlist(let id) = $0.item, $0.isFolder { return id == folderID }
                return false
            }) {
                let idx = SidebarEditing.insertionIndex(insertIndex, count: targetFolder.children.count)
                targetFolder.children.insert(movedNode, at: idx)
                outline.reloadData()
                outline.expandItem(targetFolder)
            } else {
                let idx = SidebarEditing.insertionIndex(insertIndex, count: playlistsSection.children.count)
                playlistsSection.children.insert(movedNode, at: idx)
                outline.reloadData()
            }
            if let prevSelected {
                select(prevSelected, in: outline)
            }
            NSAnimationContext.endGrouping()
            skipNextReload = true
        }

        // Drops are decided by `MusicDropOutlineView` itself (it answers the drag events, see there): the
        // table's own validate/accept path is what draws the frame we don't want.

        private var busyDevices: Set<String> = []
        func updateActivity(_ devices: Set<String>, in outline: NSOutlineView) {
            busyDevices = devices
            for row in 0..<outline.numberOfRows {
                guard let node = outline.item(atRow: row) as? Node,
                      case .device(let id) = node.item,
                      let cell = outline.view(atColumn: 0, row: row, makeIfNecessary: false) as? SidebarCell else { continue }
                cell.ejectButton?.isBusy = devices.contains(id)
            }
        }
        func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
            NeutralSidebarRow()
        }

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            (item as? Node)?.children.count ?? sections.count
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            (item as? Node)?.children[index] ?? sections[index]
        }

        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            guard let node = item as? Node else { return false }
            return node.isGroup || node.isFolder
        }

        /// The library's own section stays open, with no disclosure arrow.
        func outlineView(_ outlineView: NSOutlineView, shouldCollapseItem item: Any) -> Bool {
            (item as? Node)?.isMain != true
        }

        func outlineView(_ outlineView: NSOutlineView, shouldShowOutlineCellForItem item: Any) -> Bool {
            (item as? Node)?.isMain != true
        }

        func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool {
            (item as? Node)?.isGroup ?? false
        }

        func outlineViewItemWillCollapse(_ notification: Notification) {
            endInlineEditAndDeselect(in: notification.object as? NSOutlineView)
        }

        func outlineViewItemWillExpand(_ notification: Notification) {
            endInlineEditAndDeselect(in: notification.object as? NSOutlineView)
        }

        private func endInlineEditAndDeselect(in outline: NSOutlineView?) {
            guard let outline else { return }
            var ended = false
            outline.enumerateAvailableRowViews { rowView, _ in
                if let cell = rowView.view(atColumn: 0) as? SidebarCell, cell.isEditingInline {
                    cell.finishInlineEdit(commit: true)
                    ended = true
                }
            }
            if ended {
                outline.window?.makeFirstResponder(outline)
            }
        }

        /// Room for the big section name; a sub-section's native caption takes less.
        func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
            guard let node = item as? Node, node.isGroup else { return max(outlineView.rowHeight, SidebarMetrics.rowHeight) }
            return node.isMain ? SidebarOutlineStyle.mainHeaderHeight : SidebarMetrics.subHeaderHeight
        }

        func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
            (item as? Node)?.item != nil
        }

        func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
            guard let node = item as? Node else { return nil }
            // The library's own section has a big title; any other group (Playlists) is a native
            // source-list header: a small gray caption the system draws and collapses.
            let id = NSUserInterfaceItemIdentifier(node.isMain ? "HeaderCell" : node.isGroup ? "SubHeaderCell" : node.ejectable ? "DeviceCell" : "DataCell")
            let cell = outlineView.makeView(withIdentifier: id, owner: nil) as? NSTableCellView
                ?? Self.makeCell(id, group: node.isGroup, main: node.isMain, ejectable: node.ejectable)
            if let eject = (cell as? SidebarCell)?.ejectButton, let item = node.item {
                eject.action = { [weak self] in self?.onEject(item) }
                if case .device(let id) = item { eject.isBusy = busyDevices.contains(id) }
            }
            cell.textField?.stringValue = node.isMain ? "" : node.title
            if node.isMain, let label = (cell as? SidebarCell)?.headerLabel { SectionTitleRollMac.show(node.title, in: label) }
            if let plus = (cell as? SidebarCell)?.plusButton, let sidebarCell = cell as? SidebarCell {
                let showMainPlus = node.isMain && SidebarEditing.canAdd(to: media)
                let showPlaylistsPlus = node.isGroup && !node.isMain && node.title == SidebarEditing.playlistsTitle
                plus.isHidden = !(showMainPlus || showPlaylistsPlus)
                sidebarCell.resetPlus()
                if showPlaylistsPlus {
                    sidebarCell.onPlus = { [weak self, weak plus, weak sidebarCell] in
                        guard let self, let plus, let sidebarCell else { return }
                        self.showPlaylistsMenu(from: plus, in: sidebarCell, includeAddMusicFolder: false)
                    }
                } else if node.isMain && media == .music {
                    sidebarCell.onPlus = { [weak self, weak plus, weak sidebarCell] in
                        guard let self, let plus, let sidebarCell else { return }
                        self.showPlaylistsMenu(from: plus, in: sidebarCell, includeAddMusicFolder: true)
                    }
                } else {
                    let target = media
                    sidebarCell.onPlus = { [weak self] in self?.onAdd(target) }
                }
            }
            if case .playlist(let id) = node.item {
                (cell as? SidebarCell)?.onRenameCommit = { [weak self] name in
                    self?.onRenamePlaylist(id, name)
                }
            } else {
                (cell as? SidebarCell)?.onRenameCommit = nil
            }
            if node.subscriptionID != nil {
                let badge = node.sourcePluginID.flatMap { pid in
                    AppModel.shared.plugins.plugins.first(where: { $0.id == pid })?.badgeSVG
                }
                // The row style's symbol size, like "clock" for Recently Added (11/13/15 pt).
                let rowSymbolSize: Double
                switch outlineView.effectiveRowSizeStyle {
                case .small: rowSymbolSize = 11
                case .large: rowSymbolSize = 15
                default: rowSymbolSize = 13
                }
                let composite = subscriptionSidebarSymbol(
                    pluginID: node.sourcePluginID,
                    parsedBadge: badge,
                    description: node.title,
                    pointSize: rowSymbolSize
                )
                (cell as? SidebarCell)?.customIcon = composite
                cell.imageView?.image = composite
            } else if let icon = node.icon {
                let image = systemSymbol(icon, pointSize: nil)
                // AppKit automatically substitutes filled variants in source lists. Keep the
                // TV Shows glyph on the explicitly requested outline `tv`, selected or not.
                (cell as? SidebarCell)?.customIcon = customSymbols[icon] != nil || icon == "tv" || icon == "microphone.dynamic.on.stand" ? image : nil
                cell.imageView?.image = image
            }
            if let sidebarCell = cell as? SidebarCell {
                if node.isSyncing {
                    sidebarCell.ensureSyncIndicators()
                    sidebarCell.syncSpinner?.isHidden = false
                    sidebarCell.syncSpinner?.startAnimation(nil)
                    sidebarCell.errorIndicator?.isHidden = true
                } else if node.hasError {
                    sidebarCell.ensureSyncIndicators()
                    sidebarCell.syncSpinner?.stopAnimation(nil)
                    sidebarCell.syncSpinner?.isHidden = true
                    sidebarCell.errorIndicator?.isHidden = false
                    sidebarCell.errorIndicator?.toolTip = node.errorTooltip ?? SidebarEditing.syncFailed
                } else {
                    sidebarCell.syncSpinner?.stopAnimation(nil)
                    sidebarCell.syncSpinner?.isHidden = true
                    sidebarCell.errorIndicator?.isHidden = true
                }
            }
            // Placeholder rows ("No iPod connected", "New Playlist…") are dimmed, as in SwiftUI.
            let dimmed = !node.isGroup && node.item == nil
            if !node.isGroup {
                cell.textField?.textColor = dimmed ? .secondaryLabelColor : nil
                cell.textField?.lineBreakMode = MacChrome.shared.isAnimatingSidebar ? .byClipping : .byTruncatingTail
            }
            (cell as? SidebarCell)?.dimmed = dimmed
            (cell as? SidebarCell)?.updateTint()
            return cell
        }

        func outlineViewSelectionDidChange(_ notification: Notification) {
            if let outline = notification.object as? NSOutlineView {
                outline.window?.invalidateCursorRects(for: outline)
            }
            guard !isSyncingSelection, let outline = notification.object as? NSOutlineView,
                  let item = (outline.item(atRow: outline.selectedRow) as? Node)?.item
            else { return }
            onSelect(item)
        }

        var suppressedSelectionItem: SidebarItem?

        func select(_ selection: SidebarItem, in outline: NSOutlineView) {
            if let suppressed = suppressedSelectionItem {
                if selection == suppressed { return }
                suppressedSelectionItem = nil
            }
            let row = findNode(for: selection).map { outline.row(forItem: $0) } ?? -1
            guard row >= 0, row != outline.selectedRow else { return }
            isSyncingSelection = true
            outline.selectRowIndexes([row], byExtendingSelection: false)
            isSyncingSelection = false
        }

        /// Source-list cells: NSTableCellView sizes the text and icon for the row size style.
        private static func makeCell(_ id: NSUserInterfaceItemIdentifier, group: Bool, main: Bool, ejectable: Bool) -> NSTableCellView {
            let cell = SidebarCell()
            cell.identifier = id
            let text = NSTextField(labelWithString: "")
            text.lineBreakMode = group ? .byClipping : .byTruncatingTail
            text.usesSingleLineMode = true
            text.maximumNumberOfLines = 1
            text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            text.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(text)
            cell.textField = text
            // Whatever ties a title to the row's right edge gives way first. While the sidebar slides open
            // or shut the row gets narrower than its icon and title together: with every constraint
            // required, Auto Layout broke the icon's width instead (22 pt down to 3), and the glyph,
            // centered in that frame, drifted left. The title is what shrinks; the icon never moves.
            func yielding(_ constraint: NSLayoutConstraint) -> NSLayoutConstraint {
                constraint.priority = NSLayoutConstraint.Priority(999)
                return constraint
            }
            var constraints: [NSLayoutConstraint] = group && !main
                ? [text.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -2)]
                : [text.centerYAnchor.constraint(equalTo: cell.centerYAnchor)]
            if ejectable {
                let eject = EjectButton()
                eject.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(eject)
                cell.ejectButton = eject
                typealias M = SidebarMetrics
                constraints += [
                    eject.widthAnchor.constraint(equalToConstant: M.ejectSize),
                    eject.heightAnchor.constraint(equalToConstant: M.ejectSize),
                    eject.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                    eject.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -M.ejectTrailing),
                    yielding(text.trailingAnchor.constraint(lessThanOrEqualTo: eject.leadingAnchor, constant: -2)),
                ]
            } else if !group {
                constraints.append(yielding(text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2)))
            } else {
                constraints.append(yielding(text.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -4)))
            }
            if group && !main {
                // A sub-section's caption lines up with the rows' icons, as in the Finder.
                constraints.append(text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: SidebarMetrics.subHeaderTextX))
                let plus = addButton(in: cell, main: false)
                constraints += [
                    plus.widthAnchor.constraint(equalToConstant: SidebarOutlineStyle.subheaderAddButtonSize),
                    plus.heightAnchor.constraint(equalToConstant: SidebarOutlineStyle.subheaderAddButtonSize),
                    plus.centerYAnchor.constraint(equalTo: text.centerYAnchor),
                    plus.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -SidebarOutlineStyle.addButtonTrailing),
                ]
            } else if group {
                constraints.append(text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2))
                let label = NSTextField(labelWithString: "")
                label.font = .systemFont(ofSize: SidebarMetrics.titleFontSize, weight: .bold)
                label.textColor = .white
                label.lineBreakMode = .byClipping
                label.usesSingleLineMode = true
                label.maximumNumberOfLines = 1
                label.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(label)
                cell.headerLabel = label
                let plus = addButton(in: cell, main: true)
                constraints += [
                    plus.widthAnchor.constraint(equalToConstant: SidebarOutlineStyle.mainAddButtonSize),
                    plus.heightAnchor.constraint(equalToConstant: SidebarOutlineStyle.mainAddButtonSize),
                    plus.centerYAnchor.constraint(equalTo: cell.centerYAnchor, constant: -SidebarMetrics.headerLift),
                    plus.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -SidebarOutlineStyle.addButtonTrailing),
                ]
                constraints += [
                    label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                    // The first title is centered on the rail's top icon (the iPod's): measured, the
                    // text sat 2.75 pt lower than it.
                    label.centerYAnchor.constraint(equalTo: cell.centerYAnchor, constant: -SidebarMetrics.headerLift),
                    yielding(label.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -24)),
                ]
            } else {
                let image = FlatImageView()
                image.translatesAutoresizingMaskIntoConstraints = false
                image.setContentCompressionResistancePriority(.required, for: .horizontal)
                image.setContentHuggingPriority(.required, for: .horizontal)
                cell.addSubview(image)
                cell.imageView = image
                // Fixed-width icon column, so every title starts at the same x.
                image.imageAlignment = .alignCenter
                constraints += [
                    image.widthAnchor.constraint(equalToConstant: SidebarMetrics.iconWidth),
                    image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                    image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                    text.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 6),
                ]
            }
            NSLayoutConstraint.activate(constraints)
            return cell
        }

        private static func addButton(in cell: SidebarCell, main: Bool) -> NSButton {
            let title = main ? SidebarEditing.add : SidebarEditing.addPlaylist
            let size = main ? SidebarOutlineStyle.mainAddGlyphSize : SidebarOutlineStyle.subheaderAddGlyphSize
            let button = NSButton(image: systemSymbol("plus.circle", description: title, pointSize: size) ?? NSImage(), target: nil, action: nil)
            button.isBordered = false
            button.contentTintColor = .secondaryLabelColor
            button.toolTip = main ? SidebarEditing.add : SidebarEditing.addPlaylistOrMusicFolder
            button.isHidden = true
            button.target = cell
            button.action = #selector(SidebarCell.plusClicked(_:))
            button.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(button)
            cell.plusButton = button
            return button
        }
    }
}
#endif
