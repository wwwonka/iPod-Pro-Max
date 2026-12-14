import Foundation

/// Why the library's files could not be read or written; the text is shown to the user.
public enum LibraryStorageError: LocalizedError, Sendable {
    /// A file and its backup are both unreadable.
    case corrupt(String)
    /// A file written by a newer version of the app.
    case unsupported(String)
    case io(String)

    public var errorDescription: String? {
        switch self {
        case .corrupt(let s): return "The iPod database is damaged: \(s)"
        case .unsupported(let s): return s
        case .io(let s): return s
        }
    }
}
