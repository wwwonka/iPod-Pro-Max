#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import iPodKit
import SwiftCrossUI

/// Inline rename actions with the same native hover language as the rail: quiet outline at
/// rest, then a white filled symbol under the pointer. AppKit tracking avoids view rebuilds.
struct MacRenameControls: NSViewRepresentable {
    var editing: Bool
    var onEdit: () -> Void
    var onConfirm: () -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> RenameControlsView {
        let view = RenameControlsView()
        view.coordinator = context.coordinator
        return view
    }
    func updateNSView(_ view: RenameControlsView, context: Context) {
        context.coordinator.onEdit = onEdit
        context.coordinator.onConfirm = onConfirm
        context.coordinator.onCancel = onCancel
        view.setEditing(editing)
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: RenameControlsView, context: Context) -> ViewSize {
        ViewSize(editing ? 56 : 24, 34)
    }

    final class Coordinator {
        var onEdit: () -> Void = {}
        var onConfirm: () -> Void = {}
        var onCancel: () -> Void = {}
    }
}

final class RenameControlsView: NSView {
    static let actionWidth: CGFloat = 20
    static let actionStep: CGFloat = 20
    static let textActionGap: CGFloat = 6
    var coordinator: MacRenameControls.Coordinator?
    private lazy var edit = makeButton(outline: "pencil", filled: "pencil", label: "Rename", action: #selector(editName(_:)))
    private lazy var confirm = makeButton(outline: "checkmark.circle", filled: "checkmark.circle.fill", label: "Confirm rename", action: #selector(confirmName(_:)))
    private lazy var cancel = makeButton(outline: "xmark.circle", filled: "xmark.circle.fill", label: "Cancel rename", action: #selector(cancelName(_:)))
    private var currentEditing: Bool?
    private var transitionRevision = 0
    private var editLeading: CGFloat = 0
    private var editingLeading: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(edit); addSubview(confirm); addSubview(cancel)
        setEditing(false)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
    func placeActions(at leading: CGFloat, editing: Bool) {
        if editing { editingLeading = leading } else { editLeading = leading }
        needsLayout = true
        layoutSubtreeIfNeeded()
    }
    func setEditing(_ editing: Bool) {
        guard currentEditing != editing else { return }
        let initial = currentEditing == nil
        currentEditing = editing
        transitionRevision += 1
        let revision = transitionRevision
        edit.isEnabled = !editing; confirm.isEnabled = editing; cancel.isEnabled = editing
        let incoming = editing ? [confirm, cancel] : [edit]
        let outgoing = editing ? [edit] : [confirm, cancel]
        for button in incoming {
            if !initial { button.prepareForAppearance() }
            button.isHidden = false
            if initial { button.alphaValue = 1 } else { button.playAppear() }
        }
        for button in outgoing {
            if initial { button.alphaValue = 0; button.isHidden = true }
            else {
                button.playDisappear { [weak self, weak button] in
                    guard self?.transitionRevision == revision else { return }
                    button?.isHidden = true
                }
            }
        }
    }
    override func layout() {
        super.layout()
        // Slightly below the title's ink center, per the optical review.
        let y = (bounds.height - 24) / 2 + 0.5
        edit.frame = NSRect(x: editLeading, y: y, width: Self.actionWidth, height: 24)
        confirm.frame = NSRect(x: editingLeading, y: y, width: Self.actionWidth, height: 24)
        cancel.frame = NSRect(x: editingLeading + Self.actionStep, y: y, width: Self.actionWidth, height: 24)
    }
    private func makeButton(outline: String, filled: String, label: String, action: Selector) -> HoverSymbolButton {
        let button = HoverSymbolButton(outline: outline, filled: filled)
        button.target = self; button.action = action
        button.setButtonType(.momentaryChange)
        button.toolTip = label; button.setAccessibilityLabel(label)
        return button
    }
    @objc private func editName(_ sender: Any?) { coordinator?.onEdit() }
    @objc private func confirmName(_ sender: Any?) { coordinator?.onConfirm() }
    @objc private func cancelName(_ sender: Any?) { coordinator?.onCancel() }
}

/// One native text control for both display and editing. Switching modes therefore cannot
/// change the glyph origin, baseline or height; only editability and first responder change.
struct MacInlineNameEditor: NSViewRepresentable {
    @Binding var text: String
    var displayText: String
    var textWidth: Int
    var editing: Bool
    var onEdit: () -> Void
    var onSubmit: (String) -> Void
    var onCancel: () -> Void
    var inputRules: DeviceNameInputRules = .general

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> InlineNameEditorView { context.coordinator.makeView() }
    func updateNSView(_ view: InlineNameEditorView, context: Context) {
        context.coordinator.update(view, text: text, displayText: displayText, textWidth: textWidth,
            editing: editing, setText: { text = $0 }, onEdit: onEdit, onSubmit: onSubmit, onCancel: onCancel, inputRules: inputRules)
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: InlineNameEditorView, context: Context) -> ViewSize {
        ViewSize(min(Double(max(320, textWidth) + 59), proposal.width ?? .infinity), 34)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        weak var field: NSTextField?
        private weak var view: InlineNameEditorView?
        private let formatter = DeviceNameFormatter()
        private var originalName = ""
        private var outsideClickMonitor: Any?
        var editing = false
        let controls = MacRenameControls.Coordinator()
        var setText: (String) -> Void = { _ in }
        var onSubmit: (String) -> Void = { _ in }
        var onCancel: () -> Void = {}

        deinit { if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) } }

        private func watchOutsideClicks() {
            stopWatchingOutsideClicks()
            outsideClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                MainActor.assumeIsolated { self?.cancelIfOutside(event) }
                return event
            }
        }
        private func stopWatchingOutsideClicks() {
            if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
            outsideClickMonitor = nil
        }
        func cancelIfOutside(_ event: NSEvent) {
            guard editing, let view else { return }
            if event.window === view.window {
                let point = view.convert(event.locationInWindow, from: nil)
                if view.bounds.contains(point) { return }
            }
            cancel()
        }

        func makeView() -> InlineNameEditorView {
            let view = InlineNameEditorView()
            field = view.field
            self.view = view
            view.field.formatter = formatter
            view.field.delegate = self
            view.field.target = self
            view.field.action = #selector(submit)
            view.field.cell?.sendsActionOnEndEditing = false
            view.controls.coordinator = controls
            return view
        }

        func update(_ view: InlineNameEditorView, text: String, displayText: String, textWidth: Int,
                    editing: Bool, setText: @escaping (String) -> Void, onEdit: @escaping () -> Void,
                    onSubmit: @escaping (String) -> Void, onCancel: @escaping () -> Void,
                    inputRules: DeviceNameInputRules = .general) {
            self.setText = setText; self.onSubmit = onSubmit; self.onCancel = onCancel
            controls.onEdit = onEdit
            controls.onConfirm = { [weak self] in self?.submit() }
            controls.onCancel = { [weak self] in self?.cancel() }
            formatter.rules = inputRules
            if editing && !self.editing { originalName = displayText }
            let field = view.field
            let wanted = editing ? text : displayText
            // AppKit owns the live draft, selection and horizontal scroll. A delayed body
            // update must not put an older binding value back into the active field editor.
            if !editing || !self.editing {
                if field.stringValue != wanted { field.stringValue = wanted }
            }
            view.update(textWidth: CGFloat(textWidth), editing: editing)
            if field.isEditable != editing { field.isEditable = editing }
            if field.isSelectable != editing { field.isSelectable = editing }
            if editing != self.editing {
                self.editing = editing
                if editing {
                    watchOutsideClicks()
                    DispatchQueue.main.async { [weak self, weak field] in
                        guard self?.editing == true, let field, let window = field.window else { return }
                        window.makeFirstResponder(field)
                        field.currentEditor()?.selectedRange = NSRange(location: 0, length: field.stringValue.utf16.count)
                        NSCursor.arrow.set()
                        if let editor = field.currentEditor() { window.invalidateCursorRects(for: editor) }
                    }
                } else {
                    stopWatchingOutsideClicks()
                    if field.currentEditor() != nil { field.window?.makeFirstResponder(nil) }
                }
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) { cancel(); return true }
            if commandSelector == #selector(NSResponder.insertNewline(_:)) { submit(); return true }
            return false
        }

        func controlTextDidChange(_ notification: Notification) { view?.positionActions() }
        private func cancel() {
            guard editing, let field else { return }
            editing = false
            stopWatchingOutsideClicks()
            field.window?.makeFirstResponder(nil)
            field.stringValue = originalName
            field.isEditable = false; field.isSelectable = false
            view?.update(textWidth: CGFloat((originalName as NSString).size(withAttributes: [.font: field.font!]).width), editing: false)
            onCancel()
        }
        // Publish once on submit; live typing only positions the native actions.
        @objc func submit() {
            guard editing, let field else { return }
            let value = field.currentEditor()?.string ?? field.stringValue
            if value.trimmingCharacters(in: .whitespaces) == originalName { cancel(); return }
            setText(value)
            onSubmit(value)
        }
    }
}

final class InlineNameEditorView: NSView {
    let field = NameTextField(frame: .zero)
    let controls = RenameControlsView(frame: .zero)
    private var textWidth: CGFloat = 320
    private var editing = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        field.cell = NameTextFieldCell(textCell: "")
        field.font = .systemFont(ofSize: 26, weight: .bold)
        field.isBordered = false; field.drawsBackground = false
        field.focusRingType = .none; field.lineBreakMode = .byClipping
        field.alignment = .left; field.maximumNumberOfLines = 1
        field.cell?.wraps = false; field.cell?.isScrollable = true
        addSubview(field)
        addSubview(controls, positioned: .above, relativeTo: field)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
    func update(textWidth: CGFloat, editing: Bool) {
        let width = max(320, textWidth)
        let resized = self.textWidth != width
        self.textWidth = width; self.editing = editing
        positionActions()
        controls.setEditing(editing)
        if resized { needsLayout = true }
    }
    func positionActions() {
        let text = field.currentEditor()?.string ?? field.stringValue
        let measured = (text as NSString).size(withAttributes: [.font: field.font!]).width
        let limit = max(0, min(textWidth, bounds.width - 59))
        controls.placeActions(at: min(limit, max(12, ceil(measured) + RenameControlsView.textActionGap)), editing: editing)
    }
    override func layout() {
        super.layout()
        let rect = NSRect(x: 0, y: 0, width: max(0, min(textWidth, bounds.width - 59)), height: bounds.height)
        if field.frame != rect { field.frame = rect }
        if controls.frame != bounds { controls.frame = bounds }
        positionActions()
    }
}
#endif
