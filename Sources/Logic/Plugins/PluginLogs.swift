import Foundation
import PluginKit

/// What plug-ins write while they run, for the log window of Developer Mode.
@MainActor
public final class PluginLogs {
    /// The plug-in whose log is open. Only it also logs its exchanges with the app.
    public private(set) var openPluginID: String?

    private let plugins: InstalledPlugins
    private var entries: [String: [PluginLogEntry]] = [:]
    private static let limit = 2000

    init(plugins: InstalledPlugins) { self.plugins = plugins }

    public subscript(pluginID: String) -> [PluginLogEntry] { entries[pluginID] ?? [] }

    public func open(_ pluginID: String) {
        if let openPluginID, openPluginID != pluginID { logExchanges(false, of: openPluginID) }
        openPluginID = pluginID
        logExchanges(true, of: pluginID)
        plugins.didChange.send()
    }

    private func logExchanges(_ enabled: Bool, of pluginID: String) {
        guard let runtime = plugins.runtime(pluginID) else { return }
        Task { await runtime.setRPCLoggingEnabled(enabled) }
    }

    public func clear(_ pluginID: String) {
        entries[pluginID] = []
        plugins.didChange.send()
    }

    public func text(of pluginID: String) -> String {
        let formatter = ISO8601DateFormatter()
        return self[pluginID].map { "[\(formatter.string(from: $0.timestamp))] [\($0.kind.rawValue)] \($0.text)" }.joined(separator: "\n")
    }

    func add(_ entry: PluginLogEntry, to pluginID: String) {
        entries[pluginID, default: []].append(entry)
        if let extra = entries[pluginID].map({ $0.count - Self.limit }), extra > 0 { entries[pluginID]?.removeFirst(extra) }
        if openPluginID == pluginID { plugins.didChange.send() }
    }

    func add(_ error: Error, to pluginID: String) {
        add(PluginLogEntry(kind: .error, text: error.localizedDescription), to: pluginID)
    }
}
