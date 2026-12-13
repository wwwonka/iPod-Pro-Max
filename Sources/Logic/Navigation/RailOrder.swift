import AppLogic
import Foundation
import iPodKit
import MediaKit
import SwiftCrossUI

/// The rail's sections: their order, chosen by dragging them, and the main sections the user hid.
/// Saved in `iPod Pro Max/Persistent Data/rail-order.json` and `rail-hidden.json`, shared by the
/// three apps; the defaults when the files are missing.
enum RailOrder {
    private static func file(_ name: String) -> URL? {
        PortableRoot.url?.appendingPathComponent("iPod Pro Max/Persistent Data/\(name)")
    }
    private static let known = SidebarItem.library + SidebarItem.otherSections

    private static func load(_ name: String) -> [SidebarItem]? {
        guard let file = file(name), let data = try? Data(contentsOf: file),
              let names = try? JSONDecoder().decode([String].self, from: data) else { return nil }
        return names.compactMap { name in known.first { $0.railName == name } }
    }

    /// Main sections taken off the rail; they come back from the rail's own menu.
    static let hidden: [SidebarItem] = (load("rail-hidden.json") ?? []).filter { SidebarItem.library.contains($0) }

    static let ordered: [SidebarItem] = normalized(load("rail-order.json") ?? SidebarItem.library, hidden: Set(hidden))

    /// The main sections first, then the pinned extras, each group in the given order; main sections
    /// added since the file was written go at the end of theirs, unless hidden.
    static func normalized(_ items: [SidebarItem], hidden: Set<SidebarItem> = []) -> [SidebarItem] {
        let libraries = items.filter { SidebarItem.library.contains($0) && !hidden.contains($0) }
        return libraries + SidebarItem.library.filter { !libraries.contains($0) && !hidden.contains($0) }
            + items.filter { SidebarItem.otherSections.contains($0) }
    }

    /// The default order for what the rail shows now.
    static func defaultOrder(of items: [SidebarItem]) -> [SidebarItem] {
        SidebarItem.library.filter(items.contains) + SidebarItem.otherSections.filter(items.contains)
    }

    /// Where a hidden main section goes back: its default place among the visible ones.
    static func showing(_ item: SidebarItem, in items: [SidebarItem]) -> [SidebarItem] {
        guard SidebarItem.library.contains(item), !items.contains(item) else { return items }
        let after = SidebarItem.library.prefix { $0 != item }
        let index = items.lastIndex { after.contains($0) }.map { $0 + 1 } ?? 0
        var result = items
        result.insert(item, at: index)
        return result
    }

    static func save(_ items: [SidebarItem]) { write(items, to: "rail-order.json") }
    static func saveHidden(_ items: [SidebarItem]) { write(items, to: "rail-hidden.json") }

    private static func write(_ items: [SidebarItem], to name: String) {
        guard let file = file(name), let data = try? JSONEncoder().encode(items.map(\.railName)) else { return }
        DispatchQueue.global(qos: .utility).async {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
    }
}
