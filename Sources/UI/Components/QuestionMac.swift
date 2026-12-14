#if canImport(AppKitBackend)
import AppKit
import AppLogic

extension Question {
    /// Asks in a standard alert; true when the user accepts.
    @MainActor func ask() -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: action)
        alert.addButton(withTitle: cancel)
        return alert.runModal() == .alertFirstButtonReturn
    }
}
#endif
