import AppLogic
#if APP_CHECKS
#if canImport(AppKitBackend)
import AppKit
import MacTheme
import ImageIO
import iPodKit

@MainActor func checkDevicePageResize() {
    func findName(_ view: NSView) -> InlineNameEditorView? {
        if let name = view as? InlineNameEditorView { return name }
        for child in view.subviews {
            if let name = findName(child) { return name }
        }
        return nil
    }
    guard let window = NSApp.windows.first(where: { $0.contentView.flatMap(findName) != nil }),
          let root = window.contentView, let name = findName(root) else {
        preconditionFailure("Resize check requires the visible iPod page")
    }
    let original = window.frame
    defer { window.setFrame(original, display: false); MacLaunchTransition.layoutForCurrentSize(window) }
    var times: [Double] = []
    var leftEdges: [CGFloat] = []
    for width in [1200.0, 1400, 1200, 1400] {
        let start = ProcessInfo.processInfo.systemUptime
        window.setContentSize(NSSize(width: width, height: 800))
        MacLaunchTransition.layoutForCurrentSize(window)
        root.layoutSubtreeIfNeeded()
        leftEdges.append(name.convert(.zero, to: root).x)
        times.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
    }
    precondition(leftEdges[1] > leftEdges[0] + 50 && abs(leftEdges[2] - leftEdges[0]) < 1,
                 "The iPod name must recenter synchronously in both directions")
    log(String(format: "PASS: iPod page recenters synchronously on resize; layout median %.2f ms, max %.2f ms", times.sorted()[times.count / 2], times.max()!))
}

/// Isolated fixtures only: never renames a mounted physical disk or changes the user's volume icon.
@MainActor func checkDeviceNamingUI() async {
    let editor = MacInlineNameEditor.Coordinator()
    let field = NSTextField(string: "iPod MiXeD")
    editor.field = field
    editor.editing = true
    var submitted = "", bound = "old binding"
    editor.setText = { bound = $0 }
    editor.onSubmit = { submitted = $0 }
    editor.submit()
    precondition(bound == "iPod MiXeD" && submitted == bound, "Submit must use the current native text, not an older binding")
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("ippm-device-ui-" + UUID().uuidString)
    await Task.detached { try! IPodDevice.createSimulatedIPod(at: root, modelNumber: "C297", name: "Check") }.value
    let device = await Task.detached { IPodDevice.detect(volume: root, simulated: true)! }.value
    await checkRenameEditorClicks(device: device)
    await checkFATNameTyping(device: device)
    await checkMainScrollerOverlay()
    let loader = MacVolumeIconLoader.shared
    let first = await loader.image(for: device)
    let second = await loader.image(for: device)
    precondition(first != nil && first === second, "Official fallback must decode and be shared from cache")
    let fallbackURL = DeviceIconCatalog.url(named: "iPod11-Black")!
    let customURL = root.appendingPathComponent(".VolumeIcon.icns")
    await Task.detached { try! FileManager.default.copyItem(at: fallbackURL, to: customURL) }.value
    loader.remove(root)
    let custom = await loader.image(for: root)
    let preferred = await loader.image(for: device)
    precondition(custom != nil && custom === preferred, "Custom volume icon must override model fallback")
    do {
        let view = MacVolumeIconImageView(frame: .zero)
        view.configure(volumeRoot: root, device: device)
        try? await Task.sleep(nanoseconds: 30_000_000)
        let previousImage = view.image
        try await DeviceIconWriter.shared.set(from: DeviceIconCatalog.url(named: "iPod9-Blue")!, on: device)
        let data = try Data(contentsOf: customURL)
        precondition(DeviceCustomIcon.pngRepresentation(in: data) != nil)
        precondition(CGImageSourceCreateWithData(data as CFData, nil) != nil, "Generated ICNS must be decodable")
        loader.invalidate(root)
        try? await Task.sleep(nanoseconds: 100_000_000)
        precondition(view.image != nil && view.image !== previousImage, "Custom icon notification must reload the visible image")
        try await DeviceIconWriter.shared.set(from: nil, on: device)
        loader.invalidate(root)
        precondition(!FileManager.default.fileExists(atPath: customURL.path))
        let resetImage = await loader.image(for: device)
        precondition(resetImage === first, "Reset must restore the cached official icon")
        log("PASS: custom icon writes a portable PNG-backed ICNS, refreshes visible image and restores official fallback")
    } catch { preconditionFailure("Custom icon fixture failed: \(error)") }
    loader.remove(root)
    await Task.detached { try? FileManager.default.removeItem(at: root) }.value
    log("PASS: rename submits current native text; official icon fallback decodes/caches; custom volume icon remains first")
}
#endif

#if canImport(AppKitBackend)
@MainActor private final class RenameEditorFixture {
    let coordinator = MacInlineNameEditor.Coordinator()
    let view: InlineNameEditorView
    let window: NSWindow
    var name = DeviceNameEdit(name: "iPod")
    var inputRules: DeviceNameInputRules
    var text: String { get { name.draft } set { name.draft = newValue } }
    var title: String { name.shown }
    var editing: Bool { get { name.isEditing } set { name.isEditing = newValue } }
    var bindingWrites = 0
    var submitted: [String] = []
    var cancelled = 0

    init(device: IPodDevice) {
        inputRules = device.isSimulated ? .general : .fat
        view = coordinator.makeView()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 100),
                          styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView!.addSubview(view)
        render()
        window.orderBack(nil)
    }
    func render() {
        let width = 320
        view.frame = NSRect(x: 20, y: 20, width: width + 59, height: 34)
        coordinator.update(view, text: text, displayText: title, textWidth: width, editing: editing,
            setText: { [weak self] in self?.text = $0; self?.bindingWrites += 1 },
            onEdit: { [weak self] in guard let self else { return }; text = title; editing = true; render() },
            onSubmit: { [weak self] in guard let self else { return }; submitted.append($0); name.save($0); render() },
            onCancel: { [weak self] in guard let self else { return }; cancelled += 1; editing = false; render() }, inputRules: inputRules)
        view.layoutSubtreeIfNeeded()
        view.controls.layoutSubtreeIfNeeded()
    }
    func button(_ tooltip: String) -> NSButton {
        view.controls.subviews.compactMap { $0 as? NSButton }.first { $0.toolTip == tooltip }!
    }
    func click(_ tooltip: String) {
        let button = button(tooltip)
        let point = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: view.superview)
        precondition(view.hitTest(point) === button, "\(tooltip) click was intercepted by another control")
        precondition(NSApp.sendAction(button.action!, to: button.target, from: button))
    }
    func inkCenterY(_ control: NSView) -> CGFloat {
        let bitmap = control.bitmapImageRepForCachingDisplay(in: control.bounds)!
        NSGraphicsContext(bitmapImageRep: bitmap)?.cgContext.clear(CGRect(origin: .zero, size: bitmap.size))
        control.cacheDisplay(in: control.bounds, to: bitmap)
        var low = bitmap.pixelsHigh, high = -1
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.05 {
                low = min(low, y); high = max(high, y)
            }
        }
        precondition(high >= low, "Missing ink in rename control")
        let fromTop = CGFloat(low + high + 1) / 2 * control.bounds.height / CGFloat(bitmap.pixelsHigh)
        let y = control.isFlipped ? fromTop : control.bounds.height - fromTop
        return control.convert(NSPoint(x: 0, y: y), to: view).y
    }
}

@MainActor private func checkRenameEditorClicks(device: IPodDevice) async {
    let fixture = RenameEditorFixture(device: device)
    defer { fixture.window.close() }
    let pencil = fixture.button("Rename")
    let cancel = fixture.button("Cancel rename")
    precondition(cancel.isHidden)
    precondition(cancel.hitTest(.zero) == nil, "Hidden cancel button must never receive a click")
    precondition(pencil.hitTest(NSPoint(x: -100, y: -100)) == nil, "Button must reject points outside its bounds")
    precondition(abs(fixture.inkCenterY(fixture.view.field) - fixture.inkCenterY(pencil) - 1) <= 0.5,
                 "Pencil must keep the reviewed one-point optical lowering")
    let pencilRect = pencil.convert(pencil.bounds, to: fixture.view)
    let measured = (fixture.title as NSString).size(withAttributes: [.font: fixture.view.field.font!]).width
    precondition(abs(pencilRect.minX - (ceil(measured) + RenameControlsView.textActionGap)) < 0.5,
                 "Pencil must have the shared explicit gap after the text")
    fixture.click("Rename")
    let confirm = fixture.button("Confirm rename") as! HoverSymbolButton
    precondition(confirm.convert(confirm.bounds, to: fixture.view) == pencilRect, "Confirm must replace pencil at the same position")
    let cancelRect = cancel.convert(cancel.bounds, to: fixture.view)
    precondition(cancelRect.minX == pencilRect.maxX, "Compact confirmation buttons must not overlap or have extra blank space")
    let hoverEvent = NSEvent.mouseEvent(with: .mouseMoved, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: fixture.window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
    confirm.mouseEntered(with: hoverEvent)
    precondition(!confirm.hovered, "New controls must stay neutral under a stationary pointer")
    confirm.mouseMoved(with: hoverEvent)
    precondition(confirm.hovered)
    confirm.mouseExited(with: hoverEvent)
    precondition(!confirm.hovered && SymbolInteraction.hoverFadeIn == RailButton.hoverFadeIn && SymbolInteraction.hoverFadeOut == RailButton.hoverFadeOut)
    precondition(fixture.editing && fixture.view.field.isEditable)
    try? await Task.sleep(nanoseconds: 450_000_000)
    precondition(pencil.isHidden && pencil.alphaValue < 0.01, "Pencil must fade out while editing")
    guard let textEditor = fixture.view.field.currentEditor() as? NSTextView else { preconditionFailure("Rename must focus its text field") }
    guard let nameEditor = textEditor as? NameFieldEditor else { preconditionFailure("Name field must own its cursor-aware editor") }
    let textRect = nameEditor.textCursorRect
    precondition(!textRect.isEmpty)
    precondition(nameEditor.cursor(at: NSPoint(x: textRect.midX, y: textRect.midY)) === NSCursor.iBeam)
    precondition(nameEditor.cursor(at: NSPoint(x: min(nameEditor.visibleRect.maxX - 1, textRect.maxX + 30), y: textRect.midY)) === NSCursor.arrow,
                 "The empty editor reserve must keep the normal arrow cursor")
    precondition(textEditor.selectedRange.length == fixture.title.utf16.count)
    let fieldFrame = fixture.view.field.frame
    for character in "iPod MiXeD" {
        textEditor.insertText(String(character), replacementRange: NSRange(location: NSNotFound, length: 0))
        let draft = textEditor.string, selection = textEditor.selectedRange
        let origin = textEditor.bounds.origin
        fixture.render() // Deliberately echo the older SwiftCrossUI binding during rapid typing.
        precondition(textEditor.string == draft && textEditor.selectedRange == selection,
                     "A delayed body update changed the native draft or caret")
        precondition(textEditor.bounds.origin == origin && fixture.view.field.frame == fieldFrame,
                     "Typing must not move or resize the native editor")
    }
    precondition(textEditor.string == "iPod MiXeD" && fixture.bindingWrites == 0,
                 "Keystrokes must remain native until submission")
    fixture.click("Confirm rename")
    precondition(fixture.submitted == ["iPod MiXeD"] && !fixture.editing && !fixture.view.field.isEditable)
    precondition(fixture.name.isSaving && fixture.title == "iPod MiXeD")
    for _ in 0..<3 {
        try? await Task.sleep(nanoseconds: 30_000_000)
        fixture.render() // Simulate an asynchronous write that has not updated the saved title yet.
        precondition(fixture.view.field.stringValue == "iPod MiXeD", "Old title flashed while saving")
    }
    fixture.name.saved()
    fixture.render()
    precondition(fixture.view.field.stringValue == "iPod MiXeD" && !fixture.name.isSaving)
    try? await Task.sleep(nanoseconds: 450_000_000)
    fixture.click("Rename")
    try? await Task.sleep(nanoseconds: 450_000_000)
    fixture.click("Cancel rename")
    precondition(!fixture.editing && fixture.cancelled == 1 && fixture.submitted.count == 1)
    try? await Task.sleep(nanoseconds: 450_000_000)
    fixture.click("Rename")
    try? await Task.sleep(nanoseconds: 450_000_000)
    precondition(fixture.coordinator.control(fixture.view.field, textView: fixture.view.field.currentEditor() as! NSTextView,
                  doCommandBy: #selector(NSResponder.cancelOperation(_:))))
    precondition(!fixture.editing && fixture.cancelled == 2)
    precondition(fixture.view.field.stringValue == "iPod MiXeD", "Escape must immediately restore the original title")
    try? await Task.sleep(nanoseconds: 450_000_000)
    fixture.click("Rename")
    try? await Task.sleep(nanoseconds: 450_000_000)
    let finalEditor = fixture.view.field.currentEditor() as! NSTextView
    finalEditor.string = "iPod Enter"
    precondition(fixture.coordinator.control(fixture.view.field, textView: finalEditor,
                  doCommandBy: #selector(NSResponder.insertNewline(_:))))
    precondition(!fixture.editing && fixture.submitted == ["iPod MiXeD", "iPod Enter"])
    fixture.name.failed()
    fixture.render()
    precondition(fixture.editing && fixture.view.field.stringValue == "iPod Enter",
                 "A failed rename must restore the draft without showing the old title first")
    let outside = NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 550, y: 80), modifierFlags: [], timestamp: 0, windowNumber: fixture.window.windowNumber, context: nil, eventNumber: 9, clickCount: 1, pressure: 1)!
    fixture.coordinator.cancelIfOutside(outside)
    precondition(!fixture.editing && fixture.view.field.stringValue == fixture.title, "An outside click cancels and restores the original name")
    fixture.click("Rename")
    try? await Task.sleep(nanoseconds: 200_000_000)
    let beforeUnchangedSubmit = fixture.submitted.count
    fixture.coordinator.submit()
    precondition(!fixture.editing && fixture.submitted.count == beforeUnchangedSubmit, "An unchanged name must cancel without submitting a rename")
    log("PASS: rapid native typing survives stale binding echoes with stable frame/caret; pending name stays visible through delayed save and failure recovery")
    log("PASS: pencil hit routes correctly; title becomes focused editable text; fade, confirm/cancel/Enter/Escape and vertical ink alignment pass")
    log("PASS: outside click restores the original name; unchanged validation performs no rename")
}
#endif

#if canImport(AppKitBackend)
@MainActor private func checkFATNameTyping(device: IPodDevice) async {
    let fixture = RenameEditorFixture(device: device)
    defer { fixture.window.close() }
    fixture.inputRules = .fat
    fixture.render()
    var alerts = 0
    (fixture.view.field.formatter as! DeviceNameFormatter).rejected = { alerts += 1 }
    fixture.click("Rename")
    try? await Task.sleep(nanoseconds: 250_000_000)
    let editor = fixture.view.field.currentEditor() as! NSTextView
    editor.insertText("ABCDEFGHIJK", replacementRange: NSRange(location: NSNotFound, length: 0))
    precondition(editor.string == "ABCDEFGHIJK")
    editor.insertText("L", replacementRange: NSRange(location: NSNotFound, length: 0))
    precondition(editor.string == "ABCDEFGHIJK" && alerts == 1, "Twelfth FAT byte must be blocked with an alert")
    editor.insertText("ABCDEFGHIJKL", replacementRange: NSRange(location: 0, length: 11))
    precondition(editor.string == "ABCDEFGHIJK" && alerts == 2, "Oversized paste must be rejected without changing the draft")
    editor.insertText("z", replacementRange: NSRange(location: 10, length: 1))
    precondition(editor.string == "ABCDEFGHIJz", "Replacing a character at the limit must remain possible")
    _ = fixture.coordinator.control(fixture.view.field, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
    precondition(fixture.view.field.stringValue == "iPod")
    for _ in 0..<4 {
        fixture.click("Rename")
        _ = fixture.coordinator.control(fixture.view.field, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
    }
    // Interrupted crossfades can finish after their nominal duration. Wait for completion,
    // with a deadline, rather than assuming that AppKit has hidden the controls after 250 ms.
    let deadline = ProcessInfo.processInfo.systemUptime + 2
    while (!fixture.button("Confirm rename").isHidden || !fixture.button("Cancel rename").isHidden)
        && ProcessInfo.processInfo.systemUptime < deadline {
        try? await Task.sleep(nanoseconds: 20_000_000)
    }
    precondition(!fixture.button("Rename").isHidden && fixture.button("Confirm rename").isHidden && fixture.button("Cancel rename").isHidden)
    log("PASS: FAT32 typing/paste stops at 11 bytes with alert; replacement, Escape and interrupted crossfades remain usable")
}

@MainActor private func checkMainScrollerOverlay() async {
    final class FlippedDocument: NSView { override var isFlipped: Bool { true } }
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let pane = NSView(frame: window.contentView!.bounds)
    pane.wantsLayer = true
    let mask = CAShapeLayer(); mask.path = CGPath(roundedRect: pane.bounds, cornerWidth: 20, cornerHeight: 20, transform: nil)
    pane.layer?.mask = mask
    window.contentView!.addSubview(pane)
    let source = NSScrollView(frame: NSRect(x: 20, y: 0, width: 300, height: 400))
    source.hasVerticalScroller = true; source.autohidesScrollers = false; source.scrollerStyle = .legacy
    source.documentView = FlippedDocument(frame: NSRect(x: 0, y: 0, width: 280, height: 2000))
    pane.addSubview(source)
    window.orderBack(nil)
    source.tile(); source.reflectScrolledClipView(source.contentView)
    FloatingScroller.attach(to: source)
    let overlay = FloatingScroller.overlay(for: source)!
    precondition(overlay.superview === window.contentView && pane.layer?.mask === mask, "Scroller must be outside the unchanged rounded content mask")
    precondition(abs(overlay.frame.maxY - (400 - CGFloat(titleBarHeight) - CGFloat(ScrollerTrackStyle.cornerInset))) < 1, "Scroller must start below the toolbar, clear of the panel corner")
    precondition(abs(overlay.verticalScroller!.knobProportion - source.verticalScroller!.knobProportion) < 0.01)
    let travel = overlay.documentView!.frame.height - overlay.contentView.bounds.height
    overlay.contentView.scroll(to: NSPoint(x: 0, y: travel / 2))
    overlay.reflectScrolledClipView(overlay.contentView)
    precondition(abs(source.verticalScroller!.doubleValue - 0.5) < 0.02, "Overlay dragging must update the original scroll position")
    pane.clipsToBounds = true
    pane.setFrameSize(NSSize(width: 200, height: 400))
    try? await Task.sleep(nanoseconds: 30_000_000)
    precondition(abs(overlay.frame.maxX - (200 - CGFloat(ScrollerTrackStyle.edgeInset))) < 1, "Scroller must follow the visible viewport while a retained page is clipped during resizing")
    var times: [Double] = []
    for step in 0..<80 {
        source.contentView.scroll(to: NSPoint(x: 0, y: CGFloat(step) * 16))
        source.reflectScrolledClipView(source.contentView)
        let start = ProcessInfo.processInfo.systemUptime
        FloatingScroller.attach(to: source)
        times.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
    }
    times.sort()
    log(String(format: "Main scroller geometry/update median %.3f ms, max %.3f ms (synthetic native fixture)", times[times.count/2], times.last!))
    log("PASS: main scroller lives above rounded mask, reaches visible top and preserves native scroll fraction")
}
#endif
#endif
