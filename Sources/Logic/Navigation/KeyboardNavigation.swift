/// Window-wide navigation keys, as in Music.app and the Finder: ⌘[ or ⌘← goes back (the same action
/// as the Back chevron), Tab and Shift-Tab move between the sidebar and the content.
/// Text editing keeps every key: the caller passes `editingText` and nothing is claimed then.
public enum KeyboardNavigation {
    public enum Action: Equatable, Sendable { case back, switchFocus }

    /// Key codes: 33 `[`, 123 left arrow, 48 Tab.
    public static func action(keyCode: UInt16, command: Bool, shift: Bool, option: Bool, control: Bool,
                              editingText: Bool) -> Action? {
        guard !editingText, !option, !control else { return nil }
        if command, !shift, keyCode == 33 || keyCode == 123 { return .back }
        if !command, keyCode == 48 { return .switchFocus }
        return nil
    }

    /// In the sidebar, Space and Return (outside a playlist's rename) do nothing rather than beep
    /// or jump by type-select. Key codes: 49 Space, 36 Return, 76 Enter.
    public static func sidebarSwallows(keyCode: UInt16) -> Bool { keyCode == 49 || keyCode == 36 || keyCode == 76 }
}
