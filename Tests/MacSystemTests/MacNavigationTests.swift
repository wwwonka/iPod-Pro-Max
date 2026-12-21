#if os(macOS)
import AppKit
import AppLogic
import Testing
@testable import AppUI

@MainActor
@Suite(.serialized) struct MacNavigationTests {
    private final class Rows: NSObject, NSTableViewDataSource {
        func numberOfRows(in tableView: NSTableView) -> Int { 2 }
        func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? { "Row \(row)" }
    }

    private func window() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 320),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        return window
    }

    private func key(_ code: UInt16, in window: NSWindow, characters: String = "",
                     modifiers: NSEvent.ModifierFlags = [.numericPad]) throws -> NSEvent {
        let arrowCharacters: [UInt16: String] = [
            123: "\u{F702}", 124: "\u{F703}", 125: "\u{F701}", 126: "\u{F700}",
        ]
        let characters = characters.isEmpty ? (arrowCharacters[code] ?? "") : characters
        return try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: code
        ))
    }

    private func send(_ code: UInt16, to window: NSWindow,
                      modifiers: NSEvent.ModifierFlags = [.numericPad]) throws {
        window.sendEvent(try key(code, in: window, modifiers: modifiers))
    }

    private func fixture() -> (NSWindow, MediaRailView, MusicDropOutlineView, Sidebar.Coordinator) {
        let window = window()
        let rail = MediaRailView(model: MediaRailModel(
            railItems: [.music, .podcasts, .videos],
            hiddenItems: [],
            swipesToDevice: false
        ))
        rail.frame = NSRect(x: 0, y: 0, width: 68, height: 320)
        let outline = MusicDropOutlineView(frame: NSRect(x: 68, y: 0, width: 352, height: 320))
        let coordinator = Sidebar.Coordinator()
        let library = Sidebar.Node(title: "Library", children: [
            Sidebar.Node(title: "Songs", icon: "music.note", item: .music),
            Sidebar.Node(title: "Podcasts", icon: "mic", item: .podcasts),
        ])
        library.isMain = true
        coordinator.sections = [library]
        coordinator.outline = outline
        outline.coordinator = coordinator
        outline.dataSource = coordinator
        outline.delegate = coordinator
        outline.headerView = nil
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("main"))
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        window.contentView?.addSubview(rail)
        window.contentView?.addSubview(outline)
        outline.reloadData()
        outline.expandItem(nil, expandChildren: true)
        rail.layoutSubtreeIfNeeded()
        return (window, rail, outline, coordinator)
    }

    @Test func actualOutlineKeyDownMovesFocusToRailAndBack() throws {
        let (window, _, outline, coordinator) = fixture()
        #expect(window.makeFirstResponder(outline))
        #expect(window.firstResponder === outline)

        try send(123, to: window, modifiers: [.command, .numericPad])
        #expect(window.firstResponder === outline)
        try send(123, to: window)
        #expect(window.firstResponder is RailButton)

        try send(124, to: window)
        #expect(window.firstResponder === outline)
        withExtendedLifetime(coordinator) {}
    }

    @Test func railKeyDownChangesSectionAndReturnsFocusToSidebar() throws {
        let (window, rail, outline, coordinator) = fixture()
        rail.onSelect = { [weak rail] in rail?.show($0) }
        #expect(window.makeFirstResponder(outline))
        try send(123, to: window)
        #expect(window.firstResponder is RailButton)

        let initialIndex = rail.sectionPosition?.index
        try send(125, to: window)
        #expect(rail.sectionPosition?.index == (initialIndex ?? -1) + 1)
        try send(124, to: window)
        #expect(window.firstResponder === outline)
        withExtendedLifetime(coordinator) {}
    }

    @Test func outlineVerticalNavigationKeepsOutlineAsFirstResponder() throws {
        let (window, _, outline, coordinator) = fixture()
        #expect(window.makeFirstResponder(outline))
        outline.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        try send(125, to: window)
        #expect(window.firstResponder === outline)
        #expect(outline.selectedRow == 2)
        withExtendedLifetime(coordinator) {}
    }

    @Test func fieldEditorKeepsCaretAndFirstResponderForArrowKeys() throws {
        let window = window()
        let field = NSTextField(string: "Keep the caret")
        window.contentView?.addSubview(field)
        #expect(window.makeFirstResponder(field))
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.setSelectedRange(NSRange(location: 5, length: 0))

        try send(123, to: window)
        #expect(window.firstResponder === editor)
        #expect(field.stringValue == "Keep the caret")
        #expect(editor.selectedRange().location == 4)
    }

    @Test func rightFromSidebarRestoresPreviouslyFocusedContentList() throws {
        let (window, _, outline, coordinator) = fixture()
        let table = NSTableView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("content")))
        let rows = Rows()
        table.dataSource = rows
        window.contentView?.addSubview(table)
        table.reloadData()
        table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)

        PageFocusMemory.shared.show(.music, in: window)
        #expect(window.makeFirstResponder(table))
        #expect(window.makeFirstResponder(outline))
        try send(124, to: window)
        #expect(window.firstResponder === table)
        #expect(table.selectedRow == 1)
        withExtendedLifetime(rows) {}
        withExtendedLifetime(coordinator) {}
    }

    @Test func contentLeftHandoffOccursOnlyAtFirstColumn() throws {
        let (window, _, outline, coordinator) = fixture()
        let table = MusicTrackTable(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        table.allowsColumnSelection = true
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("first")))
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("second")))
        window.contentView?.addSubview(table)
        #expect(window.makeFirstResponder(table))

        table.selectColumnIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        try send(123, to: window)
        #expect(window.firstResponder === table)

        table.selectColumnIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        try send(123, to: window)
        #expect(window.firstResponder === outline)
        withExtendedLifetime(coordinator) {}
    }
}
#endif
