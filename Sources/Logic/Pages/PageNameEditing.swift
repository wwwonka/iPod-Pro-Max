import Foundation

/// Keeps the confirmed name while the field holds a draft. A submit is optimistic until refreshed.
public struct PageNameEditing {
    public private(set) var name = ""
    public private(set) var isEditing = false

    public init() {}
    public mutating func receive(_ name: String) { self.name = name }

    @discardableResult
    public mutating func setEditing(_ on: Bool) -> Bool {
        guard on != isEditing else { return false }
        isEditing = on
        return true
    }

    public func proposedName(_ draft: String) -> String? {
        guard isEditing else { return nil }
        let proposed = draft.trimmingCharacters(in: .whitespaces)
        guard !proposed.isEmpty, proposed != name else { return nil }
        return proposed
    }
}
