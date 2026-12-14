/// A yes-or-no question to the user. Logic writes the words; the UI shows them in this OS's dialog.
public struct Question: Equatable, Sendable {
    public var title: String
    public var detail: String
    /// The button that says yes, then the one that changes nothing.
    public var action: String
    public var cancel: String

    public init(title: String, detail: String, action: String, cancel: String = "Cancel") {
        self.title = title
        self.detail = detail
        self.action = action
        self.cancel = cancel
    }
}
