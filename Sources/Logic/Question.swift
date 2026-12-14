/// A question to the user. Logic writes the words; the UI shows them in this OS's dialog.
public struct Question: Equatable, Sendable {
    public var title: String
    public var detail: String
    /// The button that says yes, then the one that changes nothing.
    public var action: String
    public var cancel: String
    /// Another way to say yes, when there are two.
    public var alternative: String?

    public enum Answer: Sendable { case action, alternative }

    public init(title: String, detail: String, action: String, alternative: String? = nil, cancel: String = "Cancel") {
        self.title = title
        self.detail = detail
        self.action = action
        self.alternative = alternative
        self.cancel = cancel
    }
}

/// Asks the user for a name, starting from `value`.
public struct NameQuestion: Equatable, Sendable {
    public var title: String
    public var detail = ""
    public var placeholder = ""
    public var value = ""
    public var action: String
}
