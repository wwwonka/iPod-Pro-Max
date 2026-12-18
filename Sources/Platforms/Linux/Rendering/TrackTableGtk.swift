#if canImport(GtkBackend)
import AppLogic
import CGtk
import Foundation
import Gtk
import GtkBackend
import MediaKit
import SubscriptionKit
import SwiftCrossUI

/// GTK: a GtkColumnView, GTK 4's virtualized table, called through the C API since
/// SwiftCrossUI doesn't wrap it (and its GtkBackend has no Table at all). The model only
/// holds one empty item per row: cells read the row by position from a Swift array.
struct TrackTable: GtkWidgetRepresentable {
    /// nil keeps the rows already shown.
    var rows: [TrackRow]?
    var isActive = true
    var onPlay: (TrackRow, [TrackRow]) -> Void = { _, _ in }
    var artworkFolder: URL?
    var playlists: [PlaylistInfo] = []
    var onAddToPlaylist: ([String], String) -> Void = { _, _ in }
    var currentPlaylistID: String?
    var onRemoveFromPlaylist: ([String], String) -> Void = { _, _ in }
    var onReorderPlaylist: (([String], Int) -> Void)? = nil
    var onSelectionChange: ([String]) -> Void = { _ in }
    /// Kept for the same call as on macOS; GTK has no sorting to reset and replaces its model.
    var viewKey = ""
    var sortScope = ""
    var listKind: TrackListKind = .allSongs
    var trackControls: TrackControls? = nil
    /// nil hides the favorite icon (lists of things that can't be favorites).
    var onToggleFavorite: (([String], Bool) -> Void)?
    /// Non-nil on subscribed playlists (`SUB-6`): shows the Status column and enables retry.
    var subscriptionPlaylistID: String? = nil
    var subscriptionStates: [String: SubscribedTrackState] = [:]
    var subscriptionRevision: Int = 0
    var onRetrySubscribedTrack: ((String, String) -> Void)? = nil
    var removeTitle = "Remove from Playlist"

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeGtkWidget(context: Context) -> Gtk.Widget {
        let coordinator = context.coordinator
        // The selection takes the model's reference (transfer full): give it one of its own,
        // so the coordinator's unref in deinit stays balanced.
        g_object_ref(cast(coordinator.model))
        let selection = gtk_multi_selection_new(cast(coordinator.model))!
        coordinator.selection = selection
        g_signal_connect_data(cast(selection), "selection-changed", unsafeBitCast(trackSelectionChanged, to: GCallback.self),
                              Unmanaged.passUnretained(coordinator).toOpaque(), nil, GConnectFlags(rawValue: 0))
        let view = gtk_column_view_new(selection)!
        g_signal_connect_data(cast(view), "activate", unsafeBitCast(activateTrack, to: GCallback.self),
                              Unmanaged.passUnretained(coordinator).toOpaque(), nil, GConnectFlags(rawValue: 0))
        let drag = gtk_drag_source_new()!
        gtk_drag_source_set_actions(drag, GDK_ACTION_COPY)
        g_signal_connect_data(cast(drag), "prepare", unsafeBitCast(prepareMusicDrag, to: GCallback.self),
            Unmanaged.passUnretained(coordinator).toOpaque(), nil, GConnectFlags(rawValue: 0))
        g_signal_connect_data(cast(drag), "drag-end", unsafeBitCast(endMusicDrag, to: GCallback.self), nil, nil, GConnectFlags(rawValue: 0))
        g_signal_connect_data(cast(drag), "drag-begin", unsafeBitCast(beginMusicDrag, to: GCallback.self), nil, nil, GConnectFlags(rawValue: 0))
        gtk_widget_add_controller(view, cast(drag))
        gtk_column_view_set_show_column_separators(cast(view), 0)
        gtk_widget_add_css_class(view, "data-table")
        // The header's contextual menu: one checked item per column, shared by every header.
        // GTK shows a column's header menu on a secondary click; boolean actions draw the checks.
        let actions = g_simple_action_group_new()!
        let menu = g_menu_new()!
        for column in columns where column.id != "status" && column.id != "favorite" {
            let action = g_simple_action_new_stateful(column.id, nil, g_variant_new_boolean(1))!
            g_simple_action_set_enabled(action, column.locked ? 0 : 1)
            g_signal_connect_data(cast(action), "activate", unsafeBitCast(toggleTrackColumn, to: GCallback.self),
                Unmanaged.passRetained(ColumnChoice(id: column.id, coordinator: coordinator)).toOpaque(), releaseColumnChoice, GConnectFlags(rawValue: 0))
            g_action_map_add_action(cast(actions), cast(action))
            coordinator.columnActions.append(cast(action))
            g_menu_append(menu, column.menuTitle, "columns." + column.id)
        }
        gtk_widget_insert_action_group(view, "columns", cast(actions))
        g_object_unref(cast(actions))
        for (index, column) in columns.enumerated() {
            let factory = gtk_signal_list_item_factory_new()
            // The handler owns its binding; GLib releases it when the handler goes away.
            let binding = Unmanaged.passRetained(CellBinding(coordinator: coordinator, column: index))
            g_signal_connect_data(cast(factory), "setup", unsafeBitCast(setupCell, to: GCallback.self),
                Unmanaged.passRetained(CellBinding(coordinator: coordinator, column: index)).toOpaque(), releaseBinding, GConnectFlags(rawValue: 0))
            g_signal_connect_data(cast(factory), "bind", unsafeBitCast(bindCell, to: GCallback.self),
                                  binding.toOpaque(), releaseBinding, GConnectFlags(rawValue: 0))
            if index == titleColumn {
                g_signal_connect_data(cast(factory), "unbind", unsafeBitCast(unbindTitleCell, to: GCallback.self),
                    Unmanaged.passRetained(CellBinding(coordinator: coordinator, column: index)).toOpaque(), releaseBinding, GConnectFlags(rawValue: 0))
            }
            let c = gtk_column_view_column_new(column.title, cast(factory))
            gtk_column_view_column_set_header_menu(c, cast(menu))
            // The view owns the column; the coordinator only shows and hides it, while the view lives.
            coordinator.columnViews.append(cast(c))
            if column.width >= 1 {
                gtk_column_view_column_set_fixed_width(c, Int32(column.width))
            } else {
                gtk_column_view_column_set_expand(c, 1)
            }
            gtk_column_view_column_set_resizable(c, 1)
            gtk_column_view_append_column(cast(view), c)
            g_object_unref(cast(c))
        }
        g_object_unref(cast(menu))
        coordinator.applyColumns()
        AppModel.shared.appearance.didChange.observe(coordinator) { [weak coordinator] in
            coordinator?.applyColumns()
            coordinator?.refreshFavorites()
        }
        let scroll = gtk_scrolled_window_new()!
        gtk_scrolled_window_set_child(cast(scroll), view)
        gtk_widget_set_hexpand(scroll, 1)
        gtk_widget_set_vexpand(scroll, 1)
        return Gtk.Widget(scroll)
    }

    func updateGtkWidget(_ widget: Gtk.Widget, context: Context) {
        let coordinator = context.coordinator
        if coordinator.isActive && !isActive { TrackDrag.end() }
        coordinator.isActive = isActive
        coordinator.onPlay = onPlay
        coordinator.onSelectionChange = onSelectionChange
        coordinator.artworkFolder = artworkFolder
        let dark = context.environment.colorScheme == .dark
        let favoritesChanged = (coordinator.onToggleFavorite == nil) != (onToggleFavorite == nil) || coordinator.dark != dark
        let subChanged = coordinator.subscriptionPlaylistID != subscriptionPlaylistID
        let subRevChanged = coordinator.subscriptionRevision != subscriptionRevision
        let listKindChanged = coordinator.listKind != listKind
        coordinator.listKind = listKind
        coordinator.onToggleFavorite = onToggleFavorite
        coordinator.subscriptionPlaylistID = subscriptionPlaylistID
        coordinator.subscriptionStates = subscriptionStates
        coordinator.subscriptionRevision = subscriptionRevision
        coordinator.onRetrySubscribedTrack = onRetrySubscribedTrack
        coordinator.dark = dark
        if subChanged || listKindChanged { coordinator.applyColumns() }
        if favoritesChanged { coordinator.refreshFavorites() }
        gtk_widget_set_visible(widget.widgetPointer, isActive ? 1 : 0)
        gtk_widget_set_sensitive(widget.widgetPointer, isActive ? 1 : 0)
        // Same rows: keep the model, and with it the selection and scroll position.
        guard let rows, !context.coordinator.rows.sameStorage(as: rows) else {
            if subRevChanged, let rows { context.coordinator.show(rows) }
            return
        }
        context.coordinator.show(rows)
    }

    final class Coordinator {
        let model = gtk_string_list_new(nil)!
        var selection: OpaquePointer?
        var isActive = true
        var rows: [TrackRow] = []
        var onPlay: (TrackRow, [TrackRow]) -> Void = { _, _ in }
        var onSelectionChange: ([String]) -> Void = { _ in }
        var artworkFolder: URL?
        var revision = 0
        var selectedPositions: Set<Int> = []
        var onToggleFavorite: (([String], Bool) -> Void)?
        var subscriptionPlaylistID: String?
        var subscriptionStates: [String: SubscribedTrackState] = [:]
        var subscriptionRevision = 0
        var onRetrySubscribedTrack: ((String, String) -> Void)?
        var dark = false
        var listKind: TrackListKind = .allSongs
        /// The columns and their menu actions, in the order of `trackColumns`.
        var columnViews: [OpaquePointer] = []
        var columnActions: [OpaquePointer] = []
        /// The title cells on screen (list item → row), to redraw their favorite icon alone.
        var titleCells: [OpaquePointer: Int] = [:]

        /// Shows and hides the columns and checks the menu to match; the model isn't touched,
        /// so the selection and the scroll position stay.
        @MainActor func applyColumns() {
            let hidden = AppModel.shared.appearance.hiddenColumns(for: listKind)
            var actionIndex = 0
            for (index, column) in columns.enumerated() where columnViews.indices.contains(index) {
                let visible = column.id == "status" ? (subscriptionPlaylistID != nil) : column.id == "favorite" ? false : (column.locked || !hidden.contains(column.id))
                gtk_column_view_column_set_visible(cast(columnViews[index]), visible ? 1 : 0)
                if column.id != "status" && column.id != "favorite", columnActions.indices.contains(actionIndex) {
                    g_simple_action_set_state(cast(columnActions[actionIndex]), g_variant_new_boolean(visible ? 1 : 0))
                    actionIndex += 1
                }
            }
        }

        /// The favorite icon of a title cell, in the chosen style; hidden for rows that can't be favorites.
        @MainActor func showFavorite(_ row: TrackRow, in button: OpaquePointer) {
            let shown = onToggleFavorite != nil && row.path != nil
            gtk_widget_set_visible(cast(button), shown ? 1 : 0)
            guard shown, let label = gtk_button_get_child(cast(button)) else { return }
            let favorite = AppModel.shared.appearance.isFavorite(row)
            gtk_label_set_markup(cast(label), symbolMarkup(favoriteSymbol(favorite), pointSize: 12, tint: favorite ? .accent : .secondary, dark: dark))
        }

        @MainActor func refreshFavorites() {
            for (item, position) in titleCells where rows.indices.contains(position) {
                guard let child = gtk_list_item_get_child(cast(item)), let button = gtk_widget_get_last_child(child) else { continue }
                showFavorite(rows[position], in: cast(button))
            }
        }

        /// The clicked row, or the whole selection when the row is part of it; a mixed selection
        /// becomes all favorites. The selection isn't changed.
        @MainActor func toggleFavorite(position: Int) {
            guard isActive, let onToggleFavorite, rows.indices.contains(position) else { return }
            let targets = (selectedPositions.contains(position) ? selectedPositions.sorted() : [position]).filter { rows.indices.contains($0) }.map { rows[$0] }
            onToggleFavorite(targets.map(\.id), targets.contains { !AppModel.shared.appearance.isFavorite($0) })
        }

        /// Replaces every item, so GTK rebinds the visible cells: O(rows) tiny objects, no widgets.
        func show(_ newRows: [TrackRow]) {
            let old = rows.count
            revision += 1
            selectedPositions.removeAll()
            titleCells.removeAll()
            rows = newRows
            let empty = strdup("")
            defer { free(empty) }
            var items = [UnsafePointer<CChar>?](repeating: UnsafePointer(empty), count: newRows.count)
            items.append(nil)
            items.withUnsafeMutableBufferPointer {
                gtk_string_list_splice(model, 0, UInt32(old), $0.baseAddress)
            }
        }

        deinit {
            g_object_unref(cast(model))
        }
    }

    final class CellBinding {
        weak var coordinator: Coordinator?
        let column: Int

        init(coordinator: Coordinator, column: Int) {
            self.coordinator = coordinator
            self.column = column
        }
    }
}

private let trackSelectionChanged: @convention(c) (OpaquePointer?, UInt32, UInt32, gpointer?) -> Void = { _, first, count, data in
    guard let data else { return }
    MainActor.assumeIsolated {
        let c = Unmanaged<TrackTable.Coordinator>.fromOpaque(data).takeUnretainedValue()
        guard c.isActive, let selection = c.selection else { return }
        let start = min(Int(first), c.rows.count)
        let end = min(c.rows.count, start + Int(count))
        if start < end {
            for position in start..<end {
                if gtk_selection_model_is_selected(selection, UInt32(position)) != 0 { c.selectedPositions.insert(position) }
                else { c.selectedPositions.remove(position) }
            }
        }
        c.onSelectionChange(c.selectedPositions.sorted().map { c.rows[$0].id })
    }
}

private let activateTrack: @convention(c) (OpaquePointer?, UInt32, gpointer?) -> Void = { _, position, data in
    guard let data else { return }
    MainActor.assumeIsolated {
        let c = Unmanaged<TrackTable.Coordinator>.fromOpaque(data).takeUnretainedValue()
        if c.isActive, c.rows.indices.contains(Int(position)) { c.onPlay(c.rows[Int(position)], c.rows) }
    }
}

private let prepareMusicDrag: @convention(c) (OpaquePointer?, Double, Double, gpointer?) -> UnsafeMutablePointer<GdkContentProvider>? = { _, _, _, data in
    guard let data else { return nil }
    return MainActor.assumeIsolated { () -> UnsafeMutablePointer<GdkContentProvider>? in
        let c = Unmanaged<TrackTable.Coordinator>.fromOpaque(data).takeUnretainedValue()
        guard c.isActive, let selection = c.selection else { return nil }
        let ids = c.rows.indices.filter { gtk_selection_model_is_selected(selection, UInt32($0)) != 0 && c.rows[$0].path != nil }.map { c.rows[$0].id }
        guard let text = TrackDrag.begin(ids) else { return nil }
        var value = GValue()
        g_value_init(&value, g_type_from_name("gchararray"))
        g_value_set_string(&value, text)
        defer { g_value_unset(&value) }
        return gdk_content_provider_new_for_value(&value)
    }
}

private let beginMusicDrag: @convention(c) (OpaquePointer?, OpaquePointer?, gpointer?) -> Void = { _, drag, _ in
    MainActor.assumeIsolated {
        showMusicDragCount(drag)
    }
}

private let endMusicDrag: @convention(c) (OpaquePointer?, OpaquePointer?, gboolean, gpointer?) -> Void = { _, _, _, _ in
    MainActor.assumeIsolated { TrackDrag.end() }
}

/// What a column's menu item carries: the column it shows or hides.
final class ColumnChoice {
    let id: String
    weak var coordinator: TrackTable.Coordinator?
    init(id: String, coordinator: TrackTable.Coordinator?) { self.id = id; self.coordinator = coordinator }
}

private let releaseColumnChoice: @convention(c) (gpointer?, UnsafeMutablePointer<GClosure>?) -> Void = { data, _ in
    guard let data else { return }
    Unmanaged<ColumnChoice>.fromOpaque(data).release()
}

private let toggleTrackColumn: @convention(c) (OpaquePointer?, OpaquePointer?, gpointer?) -> Void = { _, _, data in
    guard let data else { return }
    let choice = Unmanaged<ColumnChoice>.fromOpaque(data).takeUnretainedValue()
    let id = choice.id
    MainActor.assumeIsolated {
        let kind = choice.coordinator?.listKind ?? .allSongs
        AppModel.shared.appearance.setColumn(id, hidden: !AppModel.shared.appearance.hiddenColumns(for: kind).contains(id), for: kind)
    }
}

/// The favorite button of a title cell: its list item gives the row when it is clicked.
final class FavoriteClick {
    weak var coordinator: TrackTable.Coordinator?
    let item: OpaquePointer
    init(coordinator: TrackTable.Coordinator?, item: OpaquePointer) { self.coordinator = coordinator; self.item = item }
}

private let releaseFavoriteClick: @convention(c) (gpointer?, UnsafeMutablePointer<GClosure>?) -> Void = { data, _ in
    guard let data else { return }
    Unmanaged<FavoriteClick>.fromOpaque(data).release()
}

private let favoriteClicked: @convention(c) (OpaquePointer?, gpointer?) -> Void = { _, data in
    guard let data else { return }
    let click = Unmanaged<FavoriteClick>.fromOpaque(data).takeUnretainedValue()
    MainActor.assumeIsolated {
        click.coordinator?.toggleFavorite(position: Int(gtk_list_item_get_position(cast(click.item))))
    }
}

private let unbindTitleCell: @convention(c) (OpaquePointer?, OpaquePointer?, gpointer?) -> Void = { _, item, data in
    guard let data, let item else { return }
    let binding = Unmanaged<TrackTable.CellBinding>.fromOpaque(data).takeUnretainedValue()
    MainActor.assumeIsolated { binding.coordinator?.titleCells[item] = nil }
}

private let releaseBinding: @convention(c) (gpointer?, UnsafeMutablePointer<GClosure>?) -> Void = { data, _ in
    guard let data else { return }
    Unmanaged<TrackTable.CellBinding>.fromOpaque(data).release()
}

private let setupCell: @convention(c) (OpaquePointer?, OpaquePointer?, gpointer?) -> Void = { _, item, data in
    let label = gtk_label_new(nil)!
    gtk_label_set_xalign(cast(label), 0)
    gtk_label_set_yalign(cast(label), 0.5)
    gtk_label_set_ellipsize(cast(label), PANGO_ELLIPSIZE_END)
    gtk_widget_set_margin_top(label, 6); gtk_widget_set_margin_bottom(label, 6)
    if let data, let item, Unmanaged<TrackTable.CellBinding>.fromOpaque(data).takeUnretainedValue().column == titleColumn {
        let box = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 10)!
        let image = gtk_image_new_from_icon_name("audio-x-generic-symbolic")!
        gtk_image_set_pixel_size(cast(image), 32); gtk_widget_set_size_request(image, 32, 32)
        // The title takes the width; the favorite icon sits at the cell's trailing edge. A
        // button keeps its click: the row is neither selected nor activated by it.
        gtk_widget_set_hexpand(label, 1)
        let favorite = gtk_button_new()!
        gtk_button_set_child(cast(favorite), gtk_label_new(nil))
        gtk_widget_add_css_class(favorite, "flat")
        gtk_widget_set_valign(favorite, GTK_ALIGN_CENTER)
        let coordinator = Unmanaged<TrackTable.CellBinding>.fromOpaque(data).takeUnretainedValue().coordinator
        g_signal_connect_data(cast(favorite), "clicked", unsafeBitCast(favoriteClicked, to: GCallback.self),
            Unmanaged.passRetained(FavoriteClick(coordinator: coordinator, item: item)).toOpaque(), releaseFavoriteClick, GConnectFlags(rawValue: 0))
        gtk_box_append(cast(box), image); gtk_box_append(cast(box), label); gtk_box_append(cast(box), favorite)
        gtk_list_item_set_child(cast(item), box)
    } else { gtk_list_item_set_child(cast(item), label) }
}

private let bindCell: @convention(c) (OpaquePointer?, OpaquePointer?, gpointer?) -> Void = { _, item, data in
    guard let data, let child = gtk_list_item_get_child(cast(item)) else { return }
    let binding = Unmanaged<TrackTable.CellBinding>.fromOpaque(data).takeUnretainedValue()
    MainActor.assumeIsolated {
        guard let c = binding.coordinator else { return }
        let position = Int(gtk_list_item_get_position(cast(item)))
        guard c.rows.indices.contains(position) else { return }
        let row = c.rows[position]
        if binding.column != titleColumn {
            if columns[binding.column].id == "status", let key = row.subscriptionKey, let state = c.subscriptionStates[key] {
                let pres = subscriptionStatusPresentation(for: state)
                gtk_label_set_text(cast(child), pres.text)
                gtk_widget_set_tooltip_text(child, pres.tooltip)
            } else {
                gtk_label_set_text(cast(child), row[keyPath: columns[binding.column].value])
                gtk_widget_set_tooltip_text(child, nil)
            }
            gtk_widget_set_opacity(child, row.path == nil ? 0.5 : 1.0)
            return
        }
        guard let item, let image = gtk_widget_get_first_child(child), let label = gtk_widget_get_next_sibling(image),
              let favorite = gtk_widget_get_next_sibling(label) else { return }
        // A list without the clickable icon still marks its favorites.
        gtk_label_set_text(cast(label), c.onToggleFavorite == nil && row.isFavorite ? AppModel.shared.appearance.favoriteIcon.filledCharacter + "  " + row.title : row.title)
        c.titleCells[item] = position
        c.showFavorite(row, in: cast(favorite))
        gtk_image_set_from_icon_name(cast(image), "audio-x-generic-symbolic")
        guard let folder = c.artworkFolder, let key = row.artworkKey else { return }
        let revision = c.revision
        g_object_ref(cast(item))
        Task { [weak c] in
            defer { g_object_unref(cast(item)) }
            let texture = await GtkThumbnailStore.shared.image(folder.appendingPathComponent(key + ".jpg"), pixels: 64)
            guard let c, c.revision == revision, gtk_list_item_get_position(cast(item)) == UInt32(position),
                  c.rows.indices.contains(position), c.rows[position].id == row.id, let texture else { return }
            gtk_image_set_from_paintable(cast(image), cast(texture.pointer))
        }
    }
}
#endif
