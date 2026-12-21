#if os(macOS)
import AppKit
import AppLogic
import MacTheme
import Testing
@testable import AppUI

@MainActor @Suite struct SectionControlsMacTests {
    private final class Flipped: NSView { override var isFlipped: Bool { true } }
    private final class Focusable: NSView { override var acceptsFirstResponder: Bool { true } }

    private struct Host {
        let window: NSWindow
        let controls: SectionControlsMac
        let other: NSView
    }

    private func makeHost() -> Host {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let root = Flipped(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        window.contentView = root
        let controls = SectionControlsMac(frame: NSRect(x: 45, y: 5, width: 350, height: 18))
        let other = Focusable(frame: NSRect(x: 0, y: 100, width: 100, height: 50))
        root.addSubview(controls)
        root.addSubview(other)
        root.layoutSubtreeIfNeeded()
        return Host(window: window, controls: controls, other: other)
    }

    private func show(_ controls: SectionControlsMac, counter: String? = nil, text: String = "",
                      scope: SectionScope = .page("albums"), onText: @escaping (String) -> Void = { _ in }) {
        controls.show(SectionControls(scope: scope, counter: counter, text: text, onText: onText))
        controls.superview?.layoutSubtreeIfNeeded()
        controls.layoutSubtreeIfNeeded()
    }

    /// The inked part of `view`, in points, between two x positions.
    private func ink(_ view: NSView, from: CGFloat, to: CGFloat) throws -> CGRect {
        let scale = 8
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width) * scale,
                                                pixelsHigh: Int(view.bounds.height) * scale, bitsPerSample: 8, samplesPerPixel: 4,
                                                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = view.bounds.size
        view.cacheDisplay(in: view.bounds, to: rep)
        var box = CGRect.null
        for y in 0..<rep.pixelsHigh {
            for x in Int(from * CGFloat(scale))..<min(rep.pixelsWide, Int(to * CGFloat(scale)))
            where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.3 {
                box = box.union(CGRect(x: CGFloat(x) / CGFloat(scale), y: CGFloat(y) / CGFloat(scale),
                                       width: 1 / CGFloat(scale), height: 1 / CGFloat(scale)))
            }
        }
        #expect(!box.isNull)
        return box
    }

    @Test func theChevronSharesTheCentreLineAndTheSidesMatch() throws {
        let button = AlbumFilterButtonMac()
        button.frame = NSRect(origin: .zero, size: button.intrinsicContentSize)
        button.layoutSubtreeIfNeeded()
        #expect(button.frame.height == 20)
        let split: CGFloat = 20.5
        let lines = try ink(button, from: 0, to: split), chevron = try ink(button, from: split, to: button.bounds.width)
        #expect(abs(lines.midY - chevron.midY) <= 0.5)
        #expect(abs(lines.midY - button.bounds.midY) <= 0.5)
        #expect((4...5).contains(chevron.minX - lines.maxX), "room between the two")
        #expect(abs(lines.minX - (button.bounds.width - chevron.maxX)) <= 0.5)
    }

    @Test(arguments: ["104 songs", "No items", "1 song", "12345 playlists"])
    func theCounterIsNeverClipped(_ text: String) throws {
        let host = makeHost()
        defer { host.window.close() }
        show(host.controls, counter: text)
        let label = host.controls.counterLabel
        let cell = try #require(label.cell)
        #expect(label.stringValue == text)
        #expect(label.frame.width >= cell.cellSize.width)
        #expect(cell.expansionFrame(withFrame: label.bounds, in: label).isEmpty)
        #expect(host.controls.counterClip.bounds.contains(label.frame))
        #expect(host.controls.counterClip.frame.maxX == host.controls.menuButton.frame.minX, "it comes out of the button's edge")
        #expect(host.controls.counterClip.frame.minX >= 0)
    }

    @Test func theCounterSlidesInOnceAndOnlyFadesOut() async throws {
        let host = makeHost()
        defer { host.window.close() }
        show(host.controls, counter: "104 songs")
        let layer = try #require(host.controls.counterLabel.layer)
        let slide = try #require(layer.animation(forKey: "entrance") as? CABasicAnimation)
        #expect(slide.keyPath == "transform.translation.x")
        #expect(slide.duration == 0.36)
        #expect((slide.fromValue as? CGFloat ?? 0) > 0, "from the right, behind the button")

        layer.removeAllAnimations()
        show(host.controls, counter: "3 songs", text: "a")
        #expect(layer.animation(forKey: "entrance") == nil, "already there: no new entrance")

        let frame = host.controls.counterLabel.frame
        show(host.controls)
        #expect(host.controls.counterText == nil)
        #expect(!host.controls.counterClip.isHidden && host.controls.counterLabel.stringValue == "3 songs")
        #expect(host.controls.counterLabel.frame == frame, "no retraction")
        #expect(layer.animation(forKey: "entrance") == nil)
        try await Task.sleep(for: .seconds(SectionControlsStyle.counterFade + 0.3))
        #expect(host.controls.counterClip.isHidden)
        #expect(SectionControlsStyle.counterFade == 0.18)
    }

    @Test func theLoupeTakesClicksAndTheCounterDoesNot() throws {
        let host = makeHost()
        defer { host.window.close() }
        show(host.controls, counter: "No items")
        let root = try #require(host.window.contentView)
        func hit(_ view: NSView, _ x: CGFloat, _ y: CGFloat) -> NSView? {
            root.hitTest(view.convert(NSPoint(x: x, y: y), to: root.superview))
        }
        let loupe = host.controls.loupe
        #expect(loupe.frame.maxX == host.controls.bounds.width)
        for point in [(1.0, 1.0), (11, 9), (17, 17)] { #expect(hit(loupe, point.0, point.1) === loupe) }
        #expect(hit(host.controls.menuButton, 10, 9) === host.controls.menuButton)
        #expect(hit(host.controls.counterClip, 5, 9) === root)
    }

    @Test func theFieldOpensTakesTheTextAndEscapeEmptiesIt() throws {
        let host = makeHost()
        defer { host.window.close() }
        var texts: [String] = []
        show(host.controls) { texts.append($0) }
        #expect(host.window.makeFirstResponder(host.other))
        host.controls.loupe.performClick(nil)
        #expect(host.controls.isOpen && host.controls.loupe.isHidden)
        let editor = try #require(host.controls.field.currentEditor() as? NSTextView)
        #expect(host.window.firstResponder === editor)
        #expect(host.controls.filterView.frame.width == SectionControlsStyle.fieldWidth)
        editor.insertText("bjork", replacementRange: NSRange(location: 0, length: 0))
        #expect(texts == ["bjork"])
        #expect(host.controls.filterView.field is NSSearchField)
        editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(texts == ["bjork", ""])
        #expect(!host.controls.isOpen && host.controls.field.stringValue.isEmpty)
        #expect(host.window.firstResponder === host.other, "the keyboard goes back")
    }

    @Test func theSameLoupeTravelsFromPlaceToPlaceWithoutACorrectionAtTheEnd() throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let host = makeHost()
        defer { host.window.close() }
        show(host.controls)
        let controls = host.controls
        func x(_ view: NSView) -> CGFloat { controls.convert(view.frame, to: nil).minX }
        func slide(_ view: NSView) throws -> CABasicAnimation {
            try #require(view.layer?.animation(forKey: "filterSlide") as? CABasicAnimation)
        }
        let closed = (glyph: x(controls.glyph), menu: x(controls.menuButton))
        #expect(closed.glyph == x(controls.loupe))
        controls.openFilter()
        controls.layoutSubtreeIfNeeded()
        let open = (glyph: x(controls.glyph), menu: x(controls.menuButton))
        #expect(open.menu < closed.menu && open.glyph < closed.glyph)
        #expect(try slide(controls.menuButton).fromValue as? CGFloat == closed.menu - open.menu)
        let arrival = try slide(controls.glyph)
        #expect(arrival.keyPath == "transform.translation.x" && arrival.duration == SectionControlsStyle.fieldOpen)
        #expect(arrival.fromValue as? CGFloat == closed.glyph - open.glyph && arrival.toValue as? CGFloat == 0)
        // The field's leading edge and the text: the loupe's own movement, so the space between them is constant.
        let width = controls.filterView.bounds.width
        for part in controls.filterView.travelling {
            let animation = try #require(part.layer.animation(forKey: "filterSlide") as? CABasicAnimation)
            let isEdge = part.keyPath == "bounds.size.width"
            #expect(animation.fromValue as? CGFloat == (isEdge ? controls.loupe.bounds.width : closed.glyph - open.glyph))
            #expect(animation.toValue as? CGFloat == (isEdge ? width : 0))
            #expect(animation.duration == arrival.duration && animation.timingFunction == arrival.timingFunction)
        }
        #expect(controls.filterView.travelling.count == 3 && controls.filterView.outline.position.x == width, "fixed trailing edge")
        #expect(controls.field.currentEditor() != nil, "the keyboard doesn't wait for the movement")
        #expect((controls.filterView.field.cell as? NSSearchFieldCell)?.searchButtonCell == nil, "one loupe")
        let glyph = controls.glyph
        controls.dismissFilter()
        controls.layoutSubtreeIfNeeded()
        #expect(controls.glyph === glyph && x(glyph) == closed.glyph && !glyph.isHidden)
        #expect(try slide(glyph).toValue as? CGFloat == 0)
        let place = controls.superview!.convert(NSPoint(x: controls.loupe.bounds.midX, y: controls.loupe.bounds.midY), from: controls.loupe)
        #expect(controls.hitTest(place) === controls.loupe, "the closing field takes no clicks")
        #expect(controls.isReachable)
        // Clicked again before the end.
        controls.openFilter()
        controls.layoutSubtreeIfNeeded()
        #expect(controls.isOpen && !controls.filterView.isHidden && x(glyph) == open.glyph)
        #expect(try slide(glyph).toValue as? CGFloat == 0)
    }

    @Test func theNativeCrossEmptiesOnceAndTheFieldStaysWithTheKeyboard() throws {
        let host = makeHost()
        defer { host.window.close() }
        var texts: [String] = []
        show(host.controls) { texts.append($0) }
        #expect(host.window.makeFirstResponder(host.other))
        host.controls.openFilter()
        let field = host.controls.filterView.field
        for text in ["blue", "red"] {
            let editor = try #require(field.currentEditor() as? NSTextView)
            editor.insertText(text, replacementRange: NSRange(location: 0, length: 0))
            show(host.controls, counter: "2 songs", text: text) { texts.append($0) }
            let opened = host.controls.openGeneration
            let cross = try #require((field.cell as? NSSearchFieldCell)?.cancelButtonCell)
            // As a click on it does, the field loses the keyboard and takes it back.
            #expect(host.window.makeFirstResponder(field))
            #expect(field.sendAction(cross.action, to: cross.target))
            #expect(field.stringValue.isEmpty && texts.last == "")
            #expect(host.controls.isOpen && host.controls.openGeneration == opened, "never closed and opened again")
            #expect(field.currentEditor() != nil && host.window.firstResponder === field.currentEditor())
            // A redraw prepared before the click.
            show(host.controls, counter: "2 songs", text: text) { texts.append($0) }
            #expect(field.stringValue.isEmpty)
            show(host.controls) { texts.append($0) }
        }
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(!host.controls.isOpen && host.window.firstResponder === host.other, "not back to the field itself")
    }

    @Test func theCaretStandsClearOfThePromptAndTheTextTakesItsPlace() throws {
        let host = makeHost()
        defer { host.window.close() }
        show(host.controls)
        host.controls.openFilter()
        let field = host.controls.filterView.field
        let editor = try #require(field.currentEditor() as? NSTextView)
        func place() -> CGFloat { editor.convert(NSPoint.zero, to: field).x }
        let empty = place()
        editor.insertText("F", replacementRange: NSRange(location: 0, length: 0))
        #expect(place() == empty + SectionControlsStyle.emptyCaretLead)
        #expect(host.controls.filterView.placeholder.isHidden)
        editor.insertText("", replacementRange: NSRange(location: 0, length: 1))
        #expect(place() == empty && !host.controls.filterView.placeholder.isHidden)
    }

    @Test func openNativeFieldCanDrawItsSurface() throws {
        let host = makeHost()
        defer { host.window.close() }
        show(host.controls)
        host.controls.openFilter()
        host.controls.layoutSubtreeIfNeeded()
        let view = host.controls.filterView
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        #expect(host.controls.filterView.field.controlSize == .small)
        #expect(host.controls.filterView.field.font?.pointSize == 11)
    }

    @Test func anEmptyFieldClosesWhenTheKeyboardLeavesAndAFilledOneStays() throws {
        let host = makeHost()
        defer { host.window.close() }
        show(host.controls)
        host.controls.openFilter()
        #expect(host.window.makeFirstResponder(host.other))
        #expect(!host.controls.isOpen)

        show(host.controls, text: "abc")
        #expect(host.controls.isOpen && host.controls.field.stringValue == "abc")
        host.controls.openFilter()
        #expect(host.window.makeFirstResponder(host.other))
        #expect(host.controls.isOpen)

        // Another section: nothing of this one stays.
        show(host.controls, scope: .page("games"))
        #expect(!host.controls.isOpen && host.controls.field.stringValue.isEmpty)
    }

    @Test func optionCommandFOpensTheFilterInFront() throws {
        let host = makeHost()
        defer { host.window.close() }
        show(host.controls)
        func key(_ flags: NSEvent.ModifierFlags) throws -> NSEvent {
            try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                          windowNumber: host.window.windowNumber, context: nil, characters: "f",
                                          charactersIgnoringModifiers: "f", isARepeat: false, keyCode: 3))
        }
        #expect(!host.controls.handleShortcut(try key(.command)), "⌘F stays the window's search")
        let cover = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        host.window.contentView?.addSubview(cover)
        #expect(!host.controls.handleShortcut(try key([.command, .option])), "an album page is over it")
        cover.removeFromSuperview()
        #expect(host.controls.handleShortcut(try key([.command, .option])))
        #expect(host.controls.isOpen && host.controls.field.currentEditor() != nil)
    }
}
#endif
