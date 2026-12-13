#if canImport(AppKitBackend)
import AppKit
import Foundation
import iPodKit
import MediaKit

/// Provides native library-backed dropdown suggestions below Metadata Editor text fields.
@MainActor
final class MetadataAutocompleteController: NSObject, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    var onTextChanged: ((NSTextField) -> Void)?
    var onCommit: ((NSTextField) -> Void)?

    private struct Registration {
        weak var field: NSTextField?
        let provider: () -> [String]
    }

    private var registrations: [ObjectIdentifier: Registration] = [:]
    private weak var activeField: NSTextField?
    private var matches: [String] = []
    private var lastTextByField: [ObjectIdentifier: String] = [:]
    private var isDeleting = false
    private let rowHeight: CGFloat = 22
    private let maxVisibleRows = 10
    private var panel: NSPanel?
    private let tableView = NSTableView()
    private let scrollView = NSScrollView()
    private let cellID = NSUserInterfaceItemIdentifier("suggestionCell")

    func register(_ field: NSTextField, values: @escaping () -> [String]) {
        registrations[ObjectIdentifier(field)] = Registration(field: field, provider: values)
        field.delegate = self
    }

    func dismiss() {
        matches = []
        activeField = nil
        isDeleting = false
        if let panel, let parent = panel.parent {
            parent.removeChildWindow(panel)
        }
        panel?.orderOut(nil)
    }

    func controlTextDidBeginEditing(_ obj: Notification) {
        if let field = obj.object as? NSTextField {
            lastTextByField[ObjectIdentifier(field)] = field.stringValue
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSTextField else { return }
        let fid = ObjectIdentifier(field)
        let prevText = lastTextByField[fid] ?? ""
        let currentText = field.stringValue
        let grew = currentText.count > prevText.count && !isDeleting
        isDeleting = false
        lastTextByField[fid] = currentText
        activeField = field
        updateSuggestions(for: field, allowInlineCompletion: grew)
        onTextChanged?(field)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        if let field = obj.object as? NSTextField, field === activeField {
            lastTextByField[ObjectIdentifier(field)] = nil
            dismiss()
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.deleteBackward(_:))
            || commandSelector == #selector(NSResponder.deleteForward(_:))
            || commandSelector == #selector(NSResponder.deleteWordBackward(_:))
            || commandSelector == #selector(NSResponder.deleteWordForward(_:)) {
            isDeleting = true
            return false
        }
        guard let panel, panel.isVisible, !matches.isEmpty else { return false }
        if commandSelector == #selector(NSResponder.moveDown(_:)) {
            let next = min(matches.count - 1, max(0, tableView.selectedRow + 1))
            tableView.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
            tableView.scrollRowToVisible(next)
            return true
        }
        if commandSelector == #selector(NSResponder.moveUp(_:)) {
            let prev = max(0, tableView.selectedRow - 1)
            tableView.selectRowIndexes(IndexSet(integer: prev), byExtendingSelection: false)
            tableView.scrollRowToVisible(prev)
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            let row = tableView.selectedRow >= 0 ? tableView.selectedRow : 0
            commitSuggestion(at: row)
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            dismiss()
            return true
        }
        if commandSelector == #selector(NSResponder.insertTab(_:)) {
            dismiss()
            return false
        }
        return false
    }

    private func updateSuggestions(for field: NSTextField, allowInlineCompletion: Bool) {
        guard let reg = registrations[ObjectIdentifier(field)], let hostWindow = field.window else {
            dismiss()
            return
        }
        var rawTyped = field.stringValue
        let query = rawTyped.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            dismiss()
            return
        }
        let foldedQuery = query.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        let candidates = reg.provider()
        var prefixMatches: [String] = []
        var containsMatches: [String] = []
        for item in candidates {
            let folded = item.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            if folded.hasPrefix(foldedQuery) {
                prefixMatches.append(item)
            } else if folded.contains(foldedQuery) {
                containsMatches.append(item)
            }
        }

        // Inline auto-completion: append the remaining suffix highlighted when typing forward at the end.
        if allowInlineCompletion,
           let best = prefixMatches.first,
           best.count > rawTyped.count,
           let editor = field.currentEditor() as? NSTextView {
            let typedUTF16 = (rawTyped as NSString).length
            let sel = editor.selectedRange
            if sel.location + sel.length == typedUTF16,
               best.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                .hasPrefix(rawTyped.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)) {
                field.stringValue = best
                lastTextByField[ObjectIdentifier(field)] = best
                let fullUTF16 = (best as NSString).length
                if fullUTF16 > typedUTF16 {
                    editor.selectedRange = NSRange(location: typedUTF16, length: fullUTF16 - typedUTF16)
                }
                rawTyped = best
            }
        }

        let combined = Array((prefixMatches + containsMatches).prefix(30))
        if combined.isEmpty {
            dismiss()
            return
        }
        matches = combined
        showPanel(under: field, in: hostWindow)
    }

    private func ensurePanel(appearance: NSAppearance?) {
        if panel == nil {
            let p = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 260, height: 120),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.level = .floating

            let glass = NSVisualEffectView()
            glass.material = .menu
            glass.blendingMode = .behindWindow
            glass.state = .active
            glass.wantsLayer = true
            glass.layer?.cornerRadius = 6
            glass.layer?.masksToBounds = true
            glass.layer?.borderWidth = 0.5
            glass.layer?.borderColor = NSColor.separatorColor.cgColor

            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("col"))
            col.resizingMask = .autoresizingMask
            tableView.addTableColumn(col)
            tableView.headerView = nil
            if #available(macOS 11, *) {
                tableView.style = .plain
            }
            tableView.backgroundColor = .clear
            tableView.rowHeight = rowHeight
            tableView.intercellSpacing = NSSize(width: 0, height: 0)
            tableView.selectionHighlightStyle = .regular
            tableView.focusRingType = .none
            tableView.dataSource = self
            tableView.delegate = self
            tableView.target = self
            tableView.action = #selector(rowClicked)

            scrollView.documentView = tableView
            scrollView.drawsBackground = false
            scrollView.automaticallyAdjustsContentInsets = false
            scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
            scrollView.hasVerticalScroller = true
            scrollView.autohidesScrollers = true
            scrollView.borderType = .noBorder
            scrollView.translatesAutoresizingMaskIntoConstraints = false

            glass.addSubview(scrollView)
            NSLayoutConstraint.activate([
                scrollView.topAnchor.constraint(equalTo: glass.topAnchor, constant: 2),
                scrollView.bottomAnchor.constraint(equalTo: glass.bottomAnchor, constant: -2),
                scrollView.leadingAnchor.constraint(equalTo: glass.leadingAnchor),
                scrollView.trailingAnchor.constraint(equalTo: glass.trailingAnchor),
            ])
            p.contentView = glass
            panel = p
        }
        panel?.appearance = appearance
    }

    private func showPanel(under field: NSTextField, in hostWindow: NSWindow) {
        ensurePanel(appearance: hostWindow.effectiveAppearance)
        guard let panel else { return }

        tableView.reloadData()
        tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        tableView.scrollRowToVisible(0)

        let visibleCount = min(maxVisibleRows, matches.count)
        let height = CGFloat(visibleCount) * rowHeight + 4
        let rectInWindow = field.convert(field.bounds, to: nil)
        let screenRect = hostWindow.convertToScreen(rectInWindow)
        let screenFrame = (hostWindow.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var y = screenRect.minY - height - 2
        if y < screenFrame.minY + 8 {
            y = screenRect.maxY + 2
        }
        let width = max(140, screenRect.width)
        if let col = tableView.tableColumns.first {
            col.width = width
        }
        panel.setFrame(NSRect(x: screenRect.minX, y: y, width: width, height: height), display: true)
        if panel.parent !== hostWindow {
            panel.parent?.removeChildWindow(panel)
            hostWindow.addChildWindow(panel, ordered: .above)
        }
        panel.orderFront(nil)
    }

    @objc private func rowClicked() {
        let clicked = tableView.clickedRow >= 0 ? tableView.clickedRow : tableView.selectedRow
        commitSuggestion(at: clicked)
    }

    private func commitSuggestion(at index: Int) {
        guard matches.indices.contains(index), let field = activeField else {
            dismiss()
            return
        }
        let value = matches[index]
        lastTextByField[ObjectIdentifier(field)] = value
        field.stringValue = value
        if let editor = field.currentEditor() as? NSTextView {
            editor.selectedRange = NSRange(location: value.count, length: 0)
        }
        dismiss()
        onCommit?(field)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { matches.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard matches.indices.contains(row) else { return nil }
        let cell = (tableView.makeView(withIdentifier: cellID, owner: nil) as? NSTableCellView) ?? {
            let v = NSTableCellView()
            v.identifier = cellID
            let label = NSTextField(labelWithString: "")
            label.font = .systemFont(ofSize: 12)
            label.lineBreakMode = .byTruncatingTail
            label.translatesAutoresizingMaskIntoConstraints = false
            v.addSubview(label)
            v.textField = label
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 8),
                label.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -8),
                label.centerYAnchor.constraint(equalTo: v.centerYAnchor),
            ])
            return v
        }()
        cell.textField?.stringValue = matches[row]
        return cell
    }
}
#endif
