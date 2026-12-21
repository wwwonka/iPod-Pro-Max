#if canImport(WinUIBackend)
import AppLogic
import Foundation
import SwiftCrossUI
import UWP
import WindowsFoundation
import WinUI
import WinUIBackend

/// A ListView of rows with the name and, in gray at the right, the song count.
struct GroupList: WinUIElementRepresentable {
    /// Includes the synthetic All entry supplied by BrowseIndex when applicable.
    var groups: [NamedGroup]
    var tracksByGroup: [String: [TrackRow]]
    var sectionIcon: String? = nil
    var favoriteIcon: FavoriteIcon = .heart
    var showsSyncCheckboxes = false
    var multipleSelection = true
    var artworkFolder: URL? = nil
    var playlists: [PlaylistInfo] = []
    var onAddToPlaylist: ([String], String) -> Void = { _, _ in }
    /// Set when the groups support a custom photo (menu, or a picture dropped on it).
    var onChoosePhoto: ((String) -> Void)? = nil
    var onPlay: (TrackRow, [TrackRow]) -> Void = { _, _ in }
    @SwiftCrossUI.Binding var selection: Set<String>

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeWinUIElement(context: Context) -> ListView {
        let list = ListView()
        list.selectionMode = multipleSelection ? .extended : .single
        list.canDragItems = true
        list.dragItemsStarting.addHandler { [weak coordinator = context.coordinator, weak list] _, args in
            guard let coordinator, let list, let args else { return }
            MainActor.assumeIsolated {
                let ids = coordinator.selectedIndexes(list).flatMap { (coordinator.tracksByGroup[coordinator.groups[$0].id] ?? []).map(\.id) }
                guard let payload = TrackDrag.begin(ids) else { args.cancel = true; return }
                do { try args.data.setText(payload) } catch { TrackDrag.end(); args.cancel = true; return }
                args.data.requestedOperation = .copy
                args.data.properties.title = "\(TrackDrag.ids.count) songs"
            }
        }
        list.dragItemsCompleted.addHandler { _, _ in MainActor.assumeIsolated { TrackDrag.end() } }
        list.selectionChanged.addHandler { [weak coordinator = context.coordinator, weak list] _, _ in
            guard let list else { return }
            MainActor.assumeIsolated { coordinator?.selectionChanged(list) }
        }
        return list
    }

    func updateWinUIElement(_ list: ListView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onSelect = { selection = $0 }
        coordinator.tracksByGroup = tracksByGroup
        if !coordinator.groups.sameStorage(as: groups) {
            coordinator.groups = groups
            coordinator.isSyncing = true
            list.items.clear()
            for group in groups { list.items.append(Self.row(group)) }
            coordinator.isSyncing = false
        }
        let indexes = Set(groups.indices.filter { selection.contains(groups[$0].id) })
        if Set(coordinator.selectedIndexes(list)) != indexes {
            coordinator.isSyncing = true
            list.selectedItems.clear()
            if multipleSelection {
                for index in indexes.sorted() { try? list.selectRange(ItemIndexRange(Int32(index), 1)) }
            } else { list.selectedIndex = Int32(indexes.first ?? -1) }
            coordinator.isSyncing = false
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, winUIElement: ListView, context: Context) -> ViewSize {
        ViewSize(proposal.width ?? 250, proposal.height ?? 400)
    }

    private static func row(_ group: NamedGroup) -> ListViewItem {
        let grid = WinUI.Grid()
        for width in [GridLength(value: 34, gridUnitType: .pixel), GridLength(value: 1, gridUnitType: .star)] {
            let column = ColumnDefinition()
            column.width = width
            grid.columnDefinitions.append(column)
        }
        grid.columnSpacing = 10
        grid.padding = Thickness(left: 0, top: 4, right: 0, bottom: 4)
        // The round cover, over a gray disc.
        let photo = Border()
        photo.width = 34
        photo.height = 34
        photo.cornerRadius = CornerRadius(topLeft: 17, topRight: 17, bottomRight: 17, bottomLeft: 17)
        photo.background = SolidColorBrush(UWP.Color(a: 40, r: 128, g: 128, b: 128))
        if let file = group.photo {
            let image = WinUI.Image()
            image.stretch = .uniformToFill
            let bitmap = BitmapImage(WindowsFoundation.Uri(file.absoluteString))
            bitmap.decodePixelWidth = 68
            image.source = bitmap
            photo.child = image
        }
        WinUI.Grid.setColumn(photo, 0)
        let text = StackPanel()
        text.verticalAlignment = .center
        let name = TextBlock()
        name.text = group.displayName ?? group.id
        name.textTrimming = .characterEllipsis
        text.children.append(name)
        if let subtitle = group.subtitle, !subtitle.isEmpty {
            let count = TextBlock()
            count.text = subtitle
            count.fontSize = 11
            count.opacity = 0.55
            count.textTrimming = .characterEllipsis
            text.children.append(count)
        }
        WinUI.Grid.setColumn(text, 1)
        grid.children.append(photo)
        grid.children.append(text)
        let item = ListViewItem()
        item.content = grid
        item.horizontalContentAlignment = .stretch
        return item
    }

    @MainActor
    final class Coordinator {
        var groups: [NamedGroup] = []
        var tracksByGroup: [String: [TrackRow]] = [:]
        var onSelect: (Set<String>) -> Void = { _ in }
        var isSyncing = false

        func selectedIndexes(_ list: ListView) -> [Int] {
            var indexes: [Int] = []
            for i in 0..<list.selectedRanges.size {
                guard let range = list.selectedRanges.getAt(i), range.firstIndex >= 0 else { continue }
                let first = Int(range.firstIndex), last = min(Int(range.lastIndex), groups.count - 1)
                if first <= last { indexes.append(contentsOf: first...last) }
            }
            return indexes
        }
        func selectionChanged(_ list: ListView) {
            guard !isSyncing else { return }
            onSelect(Set(selectedIndexes(list).map { groups[$0].id }))
        }
    }
}
#endif
