import AppLogic

/// What a page hands to its section's `[counter] [☰ ⌄] [🔍]`: data and closures.
struct SectionControls {
    var scope: SectionScope
    var counter: String?
    var text: String
    var onText: (String) -> Void
}
