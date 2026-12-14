import PluginKit

/// What a plug-in's setting is worth now, ready to be shown: the value saved, or the one to start
/// from.
public enum PluginSettingValue: Equatable {
    case toggle(Bool)
    case text(String)
    case secret(String)
    case number(Int)
    /// Nil when the plug-in offers nothing to choose from.
    case choice(PluginEnumOption?, of: [PluginEnumOption])
    case order([PluginEnumOption])
    case folder(Folder)
    /// Shown from the plug-in's account.
    case account
    case action(PluginSettings.ActionState)
    case note(String)

    public struct Folder: Equatable {
        public var path: String?
        public var isMissing = false
        /// There is a usual folder to go back to.
        public var canReset = false

        public var title: String { path ?? "Not set" }
    }
}

extension PluginSettingDefinition {
    public var title: String { label ?? key }

    /// The nearest number this setting takes.
    public func allowed(_ number: Int) -> Int { Swift.min(Swift.max(number, min ?? .min), max ?? .max) }

    func number(_ saved: JSONValue?) -> Int { saved?.intValue ?? defaultValue?.intValue ?? Swift.max(0, min ?? .min) }

    func choice(_ saved: JSONValue?) -> PluginEnumOption? {
        let value = saved?.stringValue ?? defaultValue?.stringValue
        return options?.first { $0.value == value } ?? options?.first
    }

    func order(_ saved: JSONValue?) -> [PluginEnumOption] {
        let options = options ?? []
        guard let saved = saved?.stringArrayValue else { return options }
        return saved.map { value in options.first { $0.value == value } ?? PluginEnumOption(value: value, label: value) }
    }
}
