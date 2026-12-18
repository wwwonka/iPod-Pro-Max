#if canImport(GtkBackend)
import AppLogic
import CGtk
import Foundation
import Gtk
import GtkBackend
import SwiftCrossUI

/// A GtkListView over a string list of the names; cells read the counts from a Swift array.
struct GroupList: GtkWidgetRepresentable {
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
    @Binding var selection: Set<String>

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeGtkWidget(context: Context) -> Gtk.Widget {
        let coordinator = context.coordinator
        // The selection takes the model's reference (transfer full): give it one of its own.
        g_object_ref(cast(coordinator.model))
        let selectionModel: OpaquePointer
        if multipleSelection { selectionModel = gtk_multi_selection_new(cast(coordinator.model))! }
        else {
            selectionModel = gtk_single_selection_new(cast(coordinator.model))!
            gtk_single_selection_set_autoselect(selectionModel, 0)
            gtk_single_selection_set_can_unselect(selectionModel, 1)
        }
        coordinator.selectionModel = selectionModel
        // Each handler owns a weak reference to the coordinator; GLib releases it with the handler,
        // so a signal after the view is gone finds nothing rather than a freed object.
        g_signal_connect_data(cast(selectionModel), "selection-changed", unsafeBitCast(groupSelected, to: GCallback.self),
                              GroupBinding.retained(coordinator), releaseGroupBinding, GConnectFlags(rawValue: 0))
        let factory = gtk_signal_list_item_factory_new()
        g_signal_connect_data(cast(factory), "setup", unsafeBitCast(setupGroup, to: GCallback.self), nil, nil, GConnectFlags(rawValue: 0))
        g_signal_connect_data(cast(factory), "bind", unsafeBitCast(bindGroup, to: GCallback.self),
                              GroupBinding.retained(coordinator), releaseGroupBinding, GConnectFlags(rawValue: 0))
        let list = gtk_list_view_new(cast(selectionModel), factory)!
        let drag = gtk_drag_source_new()!
        gtk_drag_source_set_actions(drag, GDK_ACTION_COPY)
        g_signal_connect_data(cast(drag), "prepare", unsafeBitCast(prepareGroupDrag, to: GCallback.self),
            GroupBinding.retained(coordinator), releaseGroupBinding, GConnectFlags(rawValue: 0))
        g_signal_connect_data(cast(drag), "drag-end", unsafeBitCast(endGroupDrag, to: GCallback.self), nil, nil, GConnectFlags(rawValue: 0))
        g_signal_connect_data(cast(drag), "drag-begin", unsafeBitCast(beginGroupDrag, to: GCallback.self), nil, nil, GConnectFlags(rawValue: 0))
        gtk_widget_add_controller(list, cast(drag))
        let scroll = gtk_scrolled_window_new()!
        gtk_scrolled_window_set_policy(cast(scroll), GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC)
        gtk_scrolled_window_set_child(cast(scroll), list)
        return Gtk.Widget(scroll)
    }

    func updateGtkWidget(_ widget: Gtk.Widget, context: Context) {
        let coordinator = context.coordinator
        coordinator.onSelect = { selection = $0 }
        coordinator.tracksByGroup = tracksByGroup
        coordinator.show(groups)
        let visible = coordinator.groups
        if let model = coordinator.selectionModel {
            coordinator.isSyncing = true
            for index in visible.indices {
                let selected = selection.contains(visible[index].id)
                if (gtk_selection_model_is_selected(cast(model), UInt32(index)) != 0) != selected {
                    if selected { gtk_selection_model_select_item(cast(model), UInt32(index), 0) }
                    else { gtk_selection_model_unselect_item(cast(model), UInt32(index)) }
                }
            }
            coordinator.isSyncing = false
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, gtkWidget: Gtk.Widget, context: Context) -> ViewSize {
        ViewSize(proposal.width ?? 250, proposal.height ?? 400)
    }

    @MainActor
    final class Coordinator {
        let model = gtk_string_list_new(nil)!
        var selectionModel: OpaquePointer?
        var groups: [NamedGroup] = []
        var tracksByGroup: [String: [TrackRow]] = [:]
        var onSelect: (Set<String>) -> Void = { _ in }
        var isSyncing = false

        func show(_ newGroups: [NamedGroup]) {
            guard !groups.sameStorage(as: newGroups) else { return }
            let old = groups.count
            groups = newGroups
            let names = newGroups.map { strdup($0.displayName ?? $0.id) }
            defer { names.forEach { free($0) } }
            var items = names.map { UnsafePointer($0) } + [nil]
            // Replacing the items drops the selection: not the user's doing.
            isSyncing = true
            items.withUnsafeMutableBufferPointer {
                gtk_string_list_splice(model, 0, UInt32(old), $0.baseAddress)
            }
            isSyncing = false
        }

        func selectionChanged() {
            guard !isSyncing, let selectionModel else { return }
            onSelect(Set(groups.indices.filter { gtk_selection_model_is_selected(cast(selectionModel), UInt32($0)) != 0 }.map { groups[$0].id }))
        }

        deinit {
            g_object_unref(cast(model))
        }
    }
}

final class GroupBinding {
    weak var coordinator: GroupList.Coordinator?

    static func retained(_ coordinator: GroupList.Coordinator) -> UnsafeMutableRawPointer {
        let binding = GroupBinding()
        binding.coordinator = coordinator
        return Unmanaged.passRetained(binding).toOpaque()
    }
}

private let releaseGroupBinding: @convention(c) (gpointer?, UnsafeMutablePointer<GClosure>?) -> Void = { data, _ in
    guard let data else { return }
    Unmanaged<GroupBinding>.fromOpaque(data).release()
}

private let setupGroup: @convention(c) (OpaquePointer?, OpaquePointer?, gpointer?) -> Void = { _, item, _ in
    MainActor.assumeIsolated { installGroupCSS() }
    let box = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 10)!
    gtk_widget_set_margin_start(box, 8)
    gtk_widget_set_margin_end(box, 8)
    gtk_widget_set_margin_top(box, 4)
    gtk_widget_set_margin_bottom(box, 4)
    // The round cover; a gray disc when the group has none.
    let photo = gtk_image_new()!
    gtk_image_set_pixel_size(cast(photo), 34)
    gtk_widget_set_size_request(photo, 34, 34)
    gtk_widget_set_overflow(photo, GTK_OVERFLOW_HIDDEN)
    gtk_widget_add_css_class(photo, "ippm-group-photo")
    let text = gtk_box_new(GTK_ORIENTATION_VERTICAL, 1)!
    gtk_widget_set_valign(text, GTK_ALIGN_CENTER)
    gtk_widget_set_hexpand(text, 1)
    let name = gtk_label_new(nil)!
    gtk_label_set_xalign(cast(name), 0)
    gtk_label_set_ellipsize(cast(name), PANGO_ELLIPSIZE_END)
    let count = gtk_label_new(nil)!
    gtk_label_set_xalign(cast(count), 0)
    gtk_label_set_ellipsize(cast(count), PANGO_ELLIPSIZE_END)
    gtk_widget_add_css_class(count, "dim-label")
    gtk_widget_add_css_class(count, "caption")
    gtk_box_append(cast(text), name)
    gtk_box_append(cast(text), count)
    gtk_box_append(cast(box), photo)
    gtk_box_append(cast(box), text)
    gtk_list_item_set_child(cast(item), box)
}
@MainActor private var groupCSSInstalled = false

@MainActor private func installGroupCSS() {
    guard !groupCSSInstalled else { return }
    groupCSSInstalled = true
    let provider = gtk_css_provider_new()!
    loadCSS(provider, ".ippm-group-photo { border-radius: 17px; background-color: alpha(currentColor, 0.12); }")
    gtk_style_context_add_provider_for_display(gdk_display_get_default(), cast(provider), 800)
}

private let bindGroup: @convention(c) (OpaquePointer?, OpaquePointer?, gpointer?) -> Void = { _, item, data in
    guard let data, let box = gtk_list_item_get_child(cast(item)),
          let photo = gtk_widget_get_first_child(box), let text = gtk_widget_get_next_sibling(photo),
          let name = gtk_widget_get_first_child(text), let count = gtk_widget_get_next_sibling(name) else { return }
    let position = Int(gtk_list_item_get_position(cast(item)))
    MainActor.assumeIsolated {
        guard let coordinator = Unmanaged<GroupBinding>.fromOpaque(data).takeUnretainedValue().coordinator,
              position < coordinator.groups.count else { return }
        let group = coordinator.groups[position]
        gtk_label_set_text(cast(name), group.displayName ?? group.id)
        gtk_label_set_text(cast(count), group.subtitle ?? "")
        gtk_widget_set_visible(count, (group.subtitle?.isEmpty == false) ? 1 : 0)
        setGtkThumbnail(photo, url: group.photo, pixels: 68)
    }
}

private let prepareGroupDrag: @convention(c) (OpaquePointer?, Double, Double, gpointer?) -> UnsafeMutablePointer<GdkContentProvider>? = { _, _, _, data in
    guard let data else { return nil }
    return MainActor.assumeIsolated {
        guard let c = Unmanaged<GroupBinding>.fromOpaque(data).takeUnretainedValue().coordinator,
              let model = c.selectionModel else { return nil }
        let ids = c.groups.indices.filter { gtk_selection_model_is_selected(cast(model), UInt32($0)) != 0 }
            .flatMap { (c.tracksByGroup[c.groups[$0].id] ?? []).map(\.id) }
        guard let payload = TrackDrag.begin(ids) else { return nil }
        var value = GValue()
        g_value_init(&value, g_type_from_name("gchararray"))
        g_value_set_string(&value, payload)
        defer { g_value_unset(&value) }
        return gdk_content_provider_new_for_value(&value)
    }
}

private let beginGroupDrag: @convention(c) (OpaquePointer?, OpaquePointer?, gpointer?) -> Void = { _, drag, _ in
    MainActor.assumeIsolated { showMusicDragCount(drag) }
}

private let endGroupDrag: @convention(c) (OpaquePointer?, OpaquePointer?, gboolean, gpointer?) -> Void = { _, _, _, _ in
    MainActor.assumeIsolated { TrackDrag.end() }
}

private let groupSelected: @convention(c) (OpaquePointer?, UInt32, UInt32, gpointer?) -> Void = { _, _, _, data in
    guard let data else { return }
    MainActor.assumeIsolated {
        Unmanaged<GroupBinding>.fromOpaque(data).takeUnretainedValue().coordinator?.selectionChanged()
    }
}
#endif
