import Foundation

public enum PluginSettingType: String, Codable, Sendable, Equatable {
    case bool
    case string
    case secret
    case int
    case `enum`
    case orderedList
    case folder
    case account
    case action
    case note
}

public struct PluginEnumOption: Codable, Sendable, Equatable, Hashable {
    public var value: String
    public var label: String

    public init(value: String, label: String) {
        self.value = value
        self.label = label
    }
}

public struct PluginVisibilityCondition: Codable, Sendable, Equatable {
    public var key: String
    public var equals: JSONValue

    public init(key: String, equals: JSONValue) {
        self.key = key
        self.equals = equals
    }
}

public struct PluginAccountField: Codable, Sendable, Equatable {
    public var key: String
    public var label: String
    public var type: String?
    public var placeholder: String?
    public var required: Bool?

    public init(
        key: String,
        label: String,
        type: String? = nil,
        placeholder: String? = nil,
        required: Bool? = nil
    ) {
        self.key = key
        self.label = label
        self.type = type
        self.placeholder = placeholder
        self.required = required
    }

    public var isSecret: Bool { type == "secret" }
    public var isRequired: Bool { required ?? true }
}

public struct PluginSettingDefinition: Codable, Sendable, Equatable {
    public var key: String
    public var type: PluginSettingType
    public var label: String?
    public var help: String?
    public var visibleIf: PluginVisibilityCondition?
    public var defaultValue: JSONValue?
    public var placeholder: String?
    public var min: Int?
    public var max: Int?
    public var unit: String?
    public var options: [PluginEnumOption]?
    public var fields: [PluginAccountField]?
    public var oauth: Bool?
    public var autoIdentity: Bool?
    public var text: String?

    enum CodingKeys: String, CodingKey {
        case key, type, label, help, visibleIf
        case defaultValue = "default"
        case placeholder, min, max, unit, options, fields, oauth, autoIdentity, text
    }

    public init(
        key: String,
        type: PluginSettingType,
        label: String? = nil,
        help: String? = nil,
        visibleIf: PluginVisibilityCondition? = nil,
        defaultValue: JSONValue? = nil,
        placeholder: String? = nil,
        min: Int? = nil,
        max: Int? = nil,
        unit: String? = nil,
        options: [PluginEnumOption]? = nil,
        fields: [PluginAccountField]? = nil,
        oauth: Bool? = nil,
        autoIdentity: Bool? = nil,
        text: String? = nil
    ) {
        self.key = key
        self.type = type
        self.label = label
        self.help = help
        self.visibleIf = visibleIf
        self.defaultValue = defaultValue
        self.placeholder = placeholder
        self.min = min
        self.max = max
        self.unit = unit
        self.options = options
        self.fields = fields
        self.oauth = oauth
        self.autoIdentity = autoIdentity
        self.text = text
    }

    public var isSecret: Bool { type == .secret }
    public var isFolder: Bool { type == .folder }
    public var isDisplayOnly: Bool { type == .note || type == .action || type == .account }
}
