import Foundation
import LibraryKit
import PluginKit

/// The plug-ins of the open library: those found on the iPod, and what runs them. Shared by the
/// parts of `PluginController`; only the controller changes it.
@MainActor
final class InstalledPlugins {
    /// Anything the Plug-ins and Accounts settings show changed.
    let didChange = ChangeSignal()
    var store: PortableLibraryStore?
    var registry: PluginRegistry?
    /// Includes the plug-ins replaced by an unpacked copy of themselves.
    var all: [DiscoveredPlugin] = []
    var enabled: Set<String> = []

    /// The plug-in in use under this id.
    subscript(id: String) -> DiscoveredPlugin? { all.first { $0.id == id && !$0.overriddenByUnpacked } }

    var inUse: [DiscoveredPlugin] { all.filter { !$0.overriddenByUnpacked } }

    func runtime(_ id: String) -> ExternalPlugin? { registry?.runtime(for: id) }

    func files(_ id: String) -> PluginSettingsStore? { registry?.settingsStore(for: id) }

    /// Changes what this computer remembers, off the main actor.
    @discardableResult
    func updateHost(_ change: @escaping @Sendable (inout KnownHost) -> Void) -> Task<Void, Never> {
        Task.detached(priority: .utility) { [store] in try? store?.updateCurrentHost { change(&$0) } }
    }
}

func isMissingFolder(_ path: String) -> Bool {
    var isFolder: ObjCBool = false
    return !FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) || !isFolder.boolValue
}
