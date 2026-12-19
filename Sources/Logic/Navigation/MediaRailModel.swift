import Foundation

/// State and decisions for the media rail: section order, hidden main sections, pinned extras,
/// swipe stepping, group-bounded reordering, and menu items.
public struct MediaRailModel {
    public struct MenuAction: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            case sync, revealInFinder, getInfo, separator, eject
        }
        public let title: String
        public let kind: Kind
        public let enabled: Bool

        public init(title: String, kind: Kind, enabled: Bool = true) {
            self.title = title
            self.kind = kind
            self.enabled = enabled
        }
    }

    public enum ButtonAction: Equatable {
        case hide(SidebarItem)
        case unpin(SidebarItem)

        public var title: String {
            switch self {
            case .hide(let item): "Hide \u{201C}\(item.railName)\u{201D}"
            case .unpin: "Unpin from Sidebar"
            }
        }
    }

    public static let connectedDevicesTitle = "Connected iPods"
    public static let moreSectionsTitle = "More sections"
    public static let showHiddenSectionsTitle = "Show Hidden Sections"
    public static let resetOrderTitle = "Reset Order"
    public static let defaultDeviceLabel = "iPod"

    public var devices: [String] = []
    public private(set) var hiddenItems: [SidebarItem]
    public private(set) var railItems: [SidebarItem]
    public private(set) var lastSelection: SidebarItem = .music
    public private(set) var pendingSection: SidebarItem?
    public let swipesToDevice: Bool

    private var moreSectionsClosedAt = Date.distantPast

    private let saveOrder: ([SidebarItem]) -> Void
    private let saveHidden: ([SidebarItem]) -> Void

    public init(
        railItems: [SidebarItem] = RailOrder.ordered,
        hiddenItems: [SidebarItem] = RailOrder.hidden,
        // The iPod page remains available by click while its swipe transition is disabled.
        swipesToDevice: Bool = false,
        saveOrder: @escaping ([SidebarItem]) -> Void = { RailOrder.save($0) },
        saveHidden: @escaping ([SidebarItem]) -> Void = { RailOrder.saveHidden($0) }
    ) {
        self.railItems = railItems
        self.hiddenItems = hiddenItems
        self.swipesToDevice = swipesToDevice
        self.saveOrder = saveOrder
        self.saveHidden = saveHidden
    }

    public var currentSection: SidebarItem? { pendingSection ?? lastSelection.media }
    public var libraryCount: Int { railItems.filter { SidebarItem.library.contains($0) }.count }
    public var canResetOrder: Bool { railItems != RailOrder.defaultOrder(of: railItems) }
    public var hiddenLibraryItems: [SidebarItem] { SidebarItem.library.filter { hiddenItems.contains($0) } }

    public func canOpenMoreSections(at now: Date) -> Bool {
        now.timeIntervalSince(moreSectionsClosedAt) > 0.3
    }

    public mutating func moreSectionsDidClose(at time: Date) {
        moreSectionsClosedAt = time
    }

    /// The pages a swipe turns through: the rail's sections.
    public var sections: [SidebarItem] {
        let device = (swipesToDevice && !devices.isEmpty) ? [SidebarItem.device(devices[0])] : []
        return device + railItems
    }

    /// The rail section `step` places after (or before) the current one; nil at either end.
    public func section(steppedBy step: Int) -> SidebarItem? {
        let all = sections
        guard let current = currentSection, let index = all.firstIndex(of: current) else { return nil }
        let next = index + step
        return all.indices.contains(next) ? all[next] : nil
    }

    /// The current section's place among the rail's sections, for the sidebar's page dots.
    public var sectionPosition: (index: Int, count: Int)? {
        let all = sections
        guard let current = currentSection, let index = all.firstIndex(of: current) else { return nil }
        return (index, all.count)
    }

    public mutating func beginSelection(_ item: SidebarItem) {
        pendingSection = item
    }

    public mutating func show(_ selection: SidebarItem) {
        lastSelection = selection
        if pendingSection == selection.media { pendingSection = nil }
    }

    public func activeDeviceID() -> String? {
        if case .device(let id) = lastSelection, devices.contains(id) { return id }
        return devices.first
    }

    public func dropDeviceID() -> String? {
        guard !devices.isEmpty else { return nil }
        return activeDeviceID()
    }

    public func deviceLabel(names: [String: String]) -> String {
        activeDeviceID().flatMap { names[$0] } ?? Self.defaultDeviceLabel
    }

    public func isSelected(isDeviceSlot: Bool, item: SidebarItem?) -> Bool {
        if isDeviceSlot {
            if case .device = lastSelection { return true }
            return false
        }
        return lastSelection.media == item
    }

    /// A button only moves within its own group: main sections or pinned extras.
    public func reorderBounds(forSlot slot: Int) -> ClosedRange<Int>? {
        guard railItems.indices.contains(slot) else { return nil }
        let isExtra = slot >= libraryCount
        let lo = isExtra ? libraryCount : 0
        let hi = isExtra ? railItems.count - 1 : libraryCount - 1
        return lo <= hi ? lo...hi : nil
    }

    public mutating func replaceOrder(_ items: [SidebarItem]) {
        railItems = items
        saveOrder(railItems)
    }

    /// True when the rail changed: a new pin then reveals itself.
    @discardableResult
    public mutating func setPinned(_ item: SidebarItem, _ pinned: Bool) -> Bool {
        guard railItems.contains(item) != pinned else { return false }
        if pinned {
            railItems.append(item)
        } else {
            railItems.removeAll { $0 == item }
        }
        saveOrder(railItems)
        return true
    }

    /// Takes a main section off the rail; the last one stays. Returns a replacement if the open page was hidden.
    public mutating func hideMainSection(_ item: SidebarItem) -> (removed: Bool, replacement: SidebarItem?) {
        guard libraryCount > 1, railItems.contains(item) else { return (false, nil) }
        railItems.removeAll { $0 == item }
        hiddenItems.append(item)
        saveOrder(railItems)
        saveHidden(hiddenItems)
        let replacement = lastSelection.media == item ? railItems.first : nil
        return (true, replacement)
    }

    @discardableResult
    public mutating func showHiddenSection(_ item: SidebarItem) -> Bool {
        guard hiddenItems.contains(item) else { return false }
        hiddenItems.removeAll { $0 == item }
        railItems = RailOrder.showing(item, in: railItems)
        saveOrder(railItems)
        saveHidden(hiddenItems)
        return true
    }

    public mutating func resetOrder() {
        railItems = RailOrder.defaultOrder(of: railItems)
        saveOrder(railItems)
    }

    public func buttonContextAction(for item: SidebarItem) -> ButtonAction? {
        if SidebarItem.library.contains(item) { return .hide(item) }
        if SidebarItem.otherSections.contains(item) { return .unpin(item) }
        return nil
    }

    public func deviceMenuActions(canReveal: Bool) -> [MenuAction] {
        [
            // Full sync isn't wired here yet (the iPod page's Sync button is dimmed too).
            MenuAction(title: "Sync", kind: .sync, enabled: false),
            MenuAction(title: "Reveal in Finder", kind: .revealInFinder, enabled: canReveal),
            MenuAction(title: "Get Info", kind: .getInfo),
            MenuAction(title: "", kind: .separator),
            MenuAction(title: "Eject", kind: .eject),
        ]
    }
}
