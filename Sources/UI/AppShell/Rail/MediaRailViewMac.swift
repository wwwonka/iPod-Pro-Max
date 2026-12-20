#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import Foundation
import MacTheme

final class MediaRailView: NSView, NSMenuDelegate {
    override var acceptsFirstResponder: Bool { true }

    var animateDeviceChanges = true
    var devices: [String] {
        get { model.devices }
        set {
            let wasEmpty = model.devices.isEmpty
            model.devices = newValue
            guard newValue.isEmpty != wasEmpty else { return }
            if animateDeviceChanges {
                animateDevicePresence(visible: !newValue.isEmpty)
            } else {
                animatingDevicePresence = false
                needsLayout = true
            }
        }
    }
    var onSelect: (SidebarItem) -> Void = { _ in }
    var mountPoints: [String: URL] = [:]
    var onEject: (String) -> Void = { _ in }

    private var model: MediaRailModel
    private var buttons: [RailButton] = []
    /// Under the libraries: a menu of the sections that aren't shown in the rail.
    private let moreButton = RailButton(title: "", target: nil, action: nil)
    private let separator = NSView()
    /// Between the main sections and the pinned extras.
    private let extrasSeparator = NSView()
    private var reordering = false
    private var animatingDevicePresence = false
    private var dropActive = false
    private var extrasPopover: ExtrasPopover?
    let swipeHighlight = RailSwipeHighlight()

    init(frame: NSRect = .zero, model: MediaRailModel = MediaRailModel()) {
        self.model = model
        super.init(frame: frame)
        registerForDraggedTypes([.string])
        buttons = [makeButton(for: nil)] + model.railItems.map { makeButton(for: $0) }
        MediaRailDropBridge.shared.railView = self
        buttons.forEach(addSubview)
        for line in [separator, extrasSeparator] {
            line.wantsLayer = true
            line.layer?.backgroundColor = NSColor.separatorColor.cgColor
            addSubview(line)
        }
        buttons[0].isHidden = true
        buttons[0].alphaValue = 0
        separator.isHidden = true
        separator.alphaValue = 0
        // The iPod button's menu is filled when it opens: it names the connected iPods.
        let deviceMenu = NSMenu()
        deviceMenu.delegate = self
        deviceMenu.autoenablesItems = false
        buttons[0].menu = deviceMenu
        moreButton.target = self
        moreButton.action = #selector(showMoreSections(_:))
        moreButton.image = systemSymbol("ellipsis", description: MediaRailModel.moreSectionsTitle, pointSize: MediaRailMetrics.symbolSize)
        moreButton.tag = -1
        moreButton.litOnClick = false
        // No name label: the menu itself opens when the pointer rests on the button.
        moreButton.onHoverRest = { [weak self] in
            guard let self else { return }
            self.showMoreSections(self.moreButton)
        }
        moreButton.setAccessibilityLabel(MediaRailModel.moreSectionsTitle)
        addSubview(moreButton)
    }
    required init?(coder: NSCoder) { fatalError() }

    func focusCurrentSection() {
        guard let item = model.currentSection,
              let button = button(for: item) ?? buttons.dropFirst().first else { return }
        window?.makeFirstResponder(button)
    }

    override func keyDown(with event: NSEvent) {
        if PageFocusMemory.keyCode(event, is: 126),
           let next = model.section(steppedBy: -1) {
            let from = model.sectionPosition?.index
            selectSection(next)
            animateKeyboardHighlight(from: from, to: next)
            return
        }
        if PageFocusMemory.keyCode(event, is: 125),
           let next = model.section(steppedBy: 1) {
            let from = model.sectionPosition?.index
            selectSection(next)
            animateKeyboardHighlight(from: from, to: next)
            return
        }
        if PageFocusMemory.keyCode(event, is: 124),
           let window {
            PageFocusMemory.focusSidebar(in: window)
            return
        }
        super.keyDown(with: event)
    }

    private func animateKeyboardHighlight(from: Int?, to item: SidebarItem) {
        let sections = model.sections
        guard let target = sections.firstIndex(of: item),
              let from else { return }
        let duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.14
        swipeHighlight.settle(
            [(0, Double(from)), (1, Double(target))],
            duration: duration,
            in: self,
            slots: sections.map(button(for:)),
            buttons: buttons,
            canHandBack: { [weak self] in
                guard let self else { return false }
                return self.model.pendingSection == nil && self.model.currentSection == item
            }
        )
    }

    // MARK: Menus

    /// A context menu opening here takes the place of the button's name, which fades as the Dock's does.
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        RailLabel.shared.fadeOut()
    }

    /// The empty space's menu: what concerns the whole rail.
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        let hidden = model.hiddenLibraryItems
        if !hidden.isEmpty {
            let show = NSMenuItem(title: MediaRailModel.showHiddenSectionsTitle, action: nil, keyEquivalent: "")
            let sub = NSMenu()
            for item in hidden {
                let row = NSMenuItem(title: item.railName, action: #selector(showHiddenSection(_:)), keyEquivalent: "")
                row.target = self
                row.representedObject = item
                sub.addItem(row)
            }
            show.submenu = sub
            menu.addItem(show)
            menu.addItem(.separator())
        }
        let reset = NSMenuItem(title: MediaRailModel.resetOrderTitle, action: #selector(resetOrder(_:)), keyEquivalent: "")
        reset.target = self
        reset.isEnabled = model.canResetOrder
        menu.autoenablesItems = false
        menu.addItem(reset)
        return menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard menu === buttons.first?.menu else { return }
        if devices.count == 1, let id = devices.first {
            addDeviceItems(for: id, to: menu)
            return
        }
        // Several iPods: one submenu each, under its name.
        for id in devices {
            let row = NSMenuItem(title: ConnectedDeviceTitles.names[id] ?? MediaRailModel.defaultDeviceLabel, action: nil, keyEquivalent: "")
            let sub = NSMenu()
            sub.autoenablesItems = false
            addDeviceItems(for: id, to: sub)
            row.submenu = sub
            menu.addItem(row)
        }
    }

    private func addDeviceItems(for id: String, to menu: NSMenu) {
        for action in model.deviceMenuActions(canReveal: mountPoints[id] != nil) {
            let selector: Selector?
            switch action.kind {
            case .sync: selector = nil
            case .revealInFinder: selector = #selector(revealDevice(_:))
            case .getInfo: selector = #selector(showDeviceInfo(_:))
            case .separator: menu.addItem(.separator()); continue
            case .eject: selector = #selector(ejectDevice(_:))
            }
            let item = NSMenuItem(title: action.title, action: selector, keyEquivalent: "")
            item.target = self
            item.representedObject = id
            item.isEnabled = action.enabled
            menu.addItem(item)
        }
    }

    @objc private func revealDevice(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let url = mountPoints[id] else { return }
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: url.path)
    }
    @objc private func showDeviceInfo(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { onSelect(.device(id)) }
    }
    @objc private func ejectDevice(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { onEject(id) }
    }

    // MARK: Buttons & Sections

    /// A rail button: the iPod's when `item` is nil.
    private func makeButton(for item: SidebarItem?) -> RailButton {
        let title = item?.railName ?? MediaRailModel.connectedDevicesTitle
        let button = RailButton(title: "", target: self, action: #selector(selectMedia(_:)))
        button.symbolImage = symbolImage(for: item, title: title)
        if button.symbolImage == nil { button.title = title }
        button.label = title
        button.item = item
        if let item {
            button.onReorder = { [weak self] in self?.reorder($0) }
            if let contextAction = model.buttonContextAction(for: item) {
                let menu = NSMenu()
                let selector = switch contextAction {
                case .hide: #selector(hideSection(_:))
                case .unpin: #selector(unpinSection(_:))
                }
                let menuItem = NSMenuItem(title: contextAction.title, action: selector, keyEquivalent: "")
                menuItem.target = self
                menuItem.representedObject = item
                menu.addItem(menuItem)
                button.menu = menu
            }
        }
        button.setAccessibilityLabel(title)
        return button
    }

    private func symbolImage(for item: SidebarItem?, title: String) -> NSImage? {
        guard #available(macOS 11, *) else { return nil }
        typealias M = MediaRailMetrics
        let size: CGFloat = switch item {
        case .music: M.musicSymbolSize
        case .podcasts: M.podcastsSymbolSize
        case .photos, .games: M.wideSymbolSize
        default: M.symbolSize
        }
        let maxWidth = (item == .photos || item == .games) ? M.wideGlyphMaxWidth : M.glyphMaxWidth
        let name = item?.icon ?? "ipod"
        let base = customSymbols[name] != nil
            ? systemSymbol(name, description: title, pointSize: size)
            : NSImage(systemSymbolName: name, accessibilityDescription: title)
        // Glyphs differ in width (photos, video and games are wider than the others): draw wide
        // ones smaller so every button reads as the same visual weight.
        var drawSize = size
        if customSymbols[name] == nil,
           let natural = base?.withSymbolConfiguration(.init(pointSize: size, weight: .regular))?.size.width,
           natural > maxWidth {
            drawSize = size * maxWidth / natural
        }
        let sized = NSImage.SymbolConfiguration(pointSize: drawSize, weight: .regular)
        if #available(macOS 13, *) {
            // One color (the iPod's symbol is multicolor by default).
            return base?.withSymbolConfiguration(sized.applying(.preferringMonochrome()))
        }
        return base?.withSymbolConfiguration(sized)
    }

    private func rebuildButtons() {
        buttons.dropFirst().forEach { $0.removeFromSuperview() }
        buttons = [buttons[0]] + model.railItems.map { makeButton(for: $0) }
        buttons.dropFirst().forEach(addSubview)
        needsLayout = true
        show(model.lastSelection)
    }

    func setPinned(_ item: SidebarItem, _ pinned: Bool) {
        guard model.setPinned(item, pinned) else { return }
        typealias M = MediaRailMetrics
        if pinned {
            let button = makeButton(for: item)
            buttons.append(button)
            addSubview(button)
            button.frame = NSRect(x: (bounds.width - M.button) / 2, y: slotY(buttons.count - 2), width: M.button, height: M.button)
            button.layoutSubtreeIfNeeded()
            button.playAppear()
            slideButtonsIntoPlace()
        } else if let button = buttons.first(where: { $0.item == item }) {
            buttons.removeAll { $0 === button }
            slideButtonsIntoPlace()
            button.playDisappear { button.removeFromSuperview() }
        }
        show(model.lastSelection)
    }

    private func slideButtonsIntoPlace() {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = MediaRailStyle.buttonSlideDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            for (index, button) in buttons.enumerated() where index > 0 { button.animator().frame.origin.y = slotY(index - 1) }
            moreButton.animator().frame.origin.y = slotY(buttons.count - 1)
        }
    }

    @objc private func unpinSection(_ sender: NSMenuItem) {
        if let item = sender.representedObject as? SidebarItem { setPinned(item, false) }
    }

    @objc private func resetOrder(_ sender: Any?) {
        model.resetOrder()
        rebuildButtons()
    }

    @objc private func hideSection(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? SidebarItem,
              let button = buttons.first(where: { $0.item == item }) else { return }
        let outcome = model.hideMainSection(item)
        guard outcome.removed else { return }
        buttons.removeAll { $0 === button }
        slideButtonsIntoPlace()
        button.playDisappear { button.removeFromSuperview() }
        if let replacement = outcome.replacement { onSelect(replacement) } else { show(model.lastSelection) }
    }

    @objc private func showHiddenSection(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? SidebarItem,
              model.showHiddenSection(item) else { return }
        rebuildButtons()
    }

    @objc private func selectMedia(_ sender: NSButton) {
        if let item = (sender as? RailButton)?.item {
            SectionTitleRollMac.pending = .choose(byRailClick: true, from: model.sectionPosition?.index,
                                                 to: model.sections.firstIndex(of: item),
                                                 reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            onSelect(item)
            return
        }
        if devices.count == 1, let id = devices.first { onSelect(.device(id)); return }
        let menu = NSMenu()
        for (index, id) in devices.enumerated() {
            let item = NSMenuItem(title: ConnectedDeviceTitles.names[id] ?? MediaRailModel.defaultDeviceLabel, action: #selector(selectDevice(_:)), keyEquivalent: "")
            item.tag = index
            item.target = self
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: sender.frame.maxX, y: sender.frame.midY), in: self)
        // Dismissed without choosing: the iPod button doesn't stay lit.
        (sender as? RailButton)?.endHover()
    }

    @objc private func selectDevice(_ sender: NSMenuItem) {
        if devices.indices.contains(sender.tag) { onSelect(.device(devices[sender.tag])) }
    }

    @objc private func showMoreSections(_ sender: NSButton) {
        // Already open, or a click that closed it (pointer still on the button) must not reopen it.
        guard extrasPopover == nil,
              model.canOpenMoreSections(at: Date()),
              let window else { return }
        let font = NSFont.menuFont(ofSize: MediaRailStyle.menuFontSize)
        let widest = SidebarItem.otherSections
            .map { ($0.railName as NSString).size(withAttributes: [.font: font]).width }
            .max() ?? MediaRailStyle.fallbackMenuTitleWidth
        let rows = SidebarItem.otherSections.map { section -> ExtraMenuRow in
            let row = ExtraMenuRow(section: section, pinned: model.railItems.contains(section),
                                   fontSize: MediaRailStyle.menuFontSize, titleWidth: ceil(widest))
            row.onOpen = { [weak self] in
                self?.extrasPopover?.dismiss(fade: false)
                self?.onSelect(section)
            }
            row.onTogglePin = { [weak self] pinned in self?.setPinned(section, pinned) }
            return row
        }
        RailLabel.shared.hide()
        let popover = ExtrasPopover(rows: rows, anchor: window.convertToScreen(sender.convert(sender.bounds, to: nil)))
        extrasPopover = popover
        let railButton = sender as? RailButton
        railButton?.menuOpen = true
        popover.onDismiss = { [weak self] in
            railButton?.menuOpen = false
            railButton?.endHover()
            self?.model.moreSectionsDidClose(at: Date())
            self?.extrasPopover = nil
        }
        popover.show()
    }

    // MARK: Selection & Swipe Integration

    func selectSection(_ item: SidebarItem) {
        model.beginSelection(item)
        onSelect(item)
    }
    var sectionPosition: (index: Int, count: Int)? { model.sectionPosition }
    var sections: [SidebarItem] { model.sections }

    private func button(for item: SidebarItem?) -> RailButton? {
        if case .device = item { return buttons.first }
        return item.flatMap { item in buttons.first { $0.item == item } }
    }

    /// `position`: the strip's, in pages of `sections`.
    func followSwipe(at position: Double, sections: [SidebarItem]) {
        swipeHighlight.follow(position, in: self, slots: sections.map(button(for:)), buttons: buttons)
    }

    func cancelSwipe() { swipeHighlight.cancel(buttons: buttons) }

    func settleSwipe(_ path: [(time: Double, position: Double)], duration: Double, sections: [SidebarItem], landingOn item: SidebarItem) {
        swipeHighlight.settle(path, duration: duration, in: self, slots: sections.map(button(for:)), buttons: buttons) { [weak self] in
            self?.model.pendingSection == nil && self?.model.currentSection == item
        }
    }

    func show(_ selection: SidebarItem) {
        model.show(selection)
        defer { swipeHighlight.handBackIfReady(buttons: buttons) { [weak self] in self?.model.pendingSection == nil } }
        buttons[0].isEnabled = !devices.isEmpty
        buttons[0].label = model.deviceLabel(names: ConnectedDeviceTitles.names)
        for (index, button) in buttons.enumerated() {
            button.isCurrent = model.isSelected(isDeviceSlot: index == 0, item: button.item)
            button.isDropTarget = index == 0 && dropActive
        }
        // The ellipsis is a menu command, not a persistent page representation.
        moreButton.isCurrent = false
    }

    // MARK: Dropping Tracks on the iPod

    private func dropTarget(for sender: any NSDraggingInfo) -> String? {
        guard let deviceID = model.dropDeviceID() else { return nil }
        let payload = musicDragPayload(in: sender.draggingPasteboard)
        guard let payload, payload == TrackDrag.payload,
              !TrackDrag.ids.isEmpty || !TrackDrag.gameFiles.isEmpty else { return nil }
        let point = convert(sender.draggingLocation, from: nil)
        let outset = MediaRailStyle.dropHitOutset
        guard buttons[0].frame.insetBy(dx: -outset, dy: -outset).contains(point) else { return nil }
        return deviceID
    }

    private func setDropActive(_ active: Bool) {
        guard dropActive != active else { return }
        dropActive = active
        show(model.lastSelection)
    }

    private func operation(for sender: any NSDraggingInfo) -> NSDragOperation {
        let target = dropTarget(for: sender)
        setDropActive(target != nil)
        return target == nil ? [] : .copy
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { operation(for: sender) }
    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { operation(for: sender) }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) { setDropActive(false) }
    override func draggingEnded(_ sender: any NSDraggingInfo) { setDropActive(false) }
    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool { dropTarget(for: sender) != nil }
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        defer { setDropActive(false) }
        guard let id = dropTarget(for: sender) else { return false }
        return TrackDrag.accept(musicDragPayload(in: sender.draggingPasteboard), device: id)
    }

    func deviceHitAtWindowPoint(_ pointInWindow: NSPoint) -> String? {
        guard AppModel.shared.devices.transfer.acceptingDrops, !devices.isEmpty,
              let button = buttons.first, !button.isHidden else { return nil }
        let pt = button.convert(pointInWindow, from: nil)
        return button.hitBounds.contains(pt) ? devices.first : nil
    }

    func setExternalDropActive(_ active: Bool) { setDropActive(active) }

    // MARK: Layout & Reordering

    private var deviceButtonY: CGFloat {
        MediaRailLayout.deviceButtonY(
            containerHeight: bounds.height, titleBarHeight: titleBarHeight,
            topGap: MediaRailMetrics.topGap, buttonSize: MediaRailMetrics.button
        )
    }

    private func slotY(_ slot: Int) -> CGFloat {
        typealias M = MediaRailMetrics
        return MediaRailLayout.slotY(
            slot: slot,
            containerHeight: bounds.height,
            titleBarHeight: titleBarHeight,
            topGap: M.topGap,
            buttonSize: M.button,
            pitch: M.pitch,
            separatorExtra: M.separatorExtra,
            libraryCount: model.libraryCount,
            hasDevices: !devices.isEmpty
        )
    }

    private func dividerFrames(x: CGFloat) -> (device: NSRect, extras: NSRect) {
        typealias M = MediaRailMetrics
        let inset = MediaRailStyle.dividerHorizontalInset
        let device = NSRect(x: x + inset, y: bounds.height - M.deviceDividerTop,
                            width: M.button - 2 * inset, height: MediaRailStyle.dividerHeight)
        let lastMain = slotY(max(model.libraryCount - 1, 0))
        let firstExtra = slotY(model.libraryCount)
        let extras = NSRect(x: x + inset,
                            y: MediaRailLayout.extrasDividerY(lastMainY: lastMain, firstExtraY: firstExtra, buttonSize: M.button),
                            width: M.button - 2 * inset, height: MediaRailStyle.dividerHeight)
        return (device, extras)
    }

    private func animateDevicePresence(visible: Bool) {
        typealias M = MediaRailMetrics
        guard window != nil, bounds.height > 0 else {
            buttons[0].isHidden = !visible
            buttons[0].alphaValue = visible ? 1 : 0
            separator.isHidden = !visible
            separator.alphaValue = visible ? 1 : 0
            needsLayout = true
            return
        }
        let x = (bounds.width - M.button) / 2
        let top = deviceButtonY
        let aboveRail = bounds.height - titleBarHeight
        let deviceFrame = NSRect(x: x, y: top, width: M.button, height: M.button)
        let hiddenDeviceFrame = NSRect(x: x, y: aboveRail, width: M.button, height: M.button)
        let dividers = dividerFrames(x: x)
        animatingDevicePresence = true
        if visible {
            buttons[0].isHidden = false
            buttons[0].frame = hiddenDeviceFrame
            buttons[0].alphaValue = 0
            separator.isHidden = false
            separator.frame = dividers.device
            separator.alphaValue = 0
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = visible ? MediaRailStyle.deviceAppearDuration : MediaRailStyle.deviceDisappearDuration
            context.timingFunction = CAMediaTimingFunction(name: visible ? .easeOut : .easeInEaseOut)
            buttons[0].animator().frame = visible ? deviceFrame : hiddenDeviceFrame
            buttons[0].animator().alphaValue = visible ? 1 : 0
            separator.animator().frame = dividers.device
            separator.animator().alphaValue = visible ? 1 : 0
            for (index, button) in buttons.enumerated() where index > 0 {
                button.animator().frame.origin.y = slotY(index - 1)
            }
            moreButton.animator().frame.origin.y = slotY(buttons.count - 1)
            extrasSeparator.animator().frame = dividers.extras
        }, completionHandler: { [weak self] in
            guard let self else { return }
            self.buttons[0].isHidden = !visible
            self.separator.isHidden = !visible
            self.animatingDevicePresence = false
            self.needsLayout = true
        })
    }

    private func reorder(_ button: RailButton) {
        guard let window, buttons.count > 2 else { return }
        typealias M = MediaRailMetrics
        var slots = Array(buttons.dropFirst())
        guard var current = slots.firstIndex(of: button),
              let boundsRange = model.reorderBounds(forSlot: current) else { return }
        let lo = boundsRange.lowerBound
        let hi = boundsRange.upperBound
        reordering = true
        addSubview(button, positioned: .above, relativeTo: nil)
        let grab = convert(window.mouseLocationOutsideOfEventStream, from: nil).y - button.frame.minY
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let pointer = convert(next.locationInWindow, from: nil).y
            let y = min(slotY(lo), max(slotY(hi), pointer - grab))
            button.frame.origin.y = y
            let target = min(hi, max(lo, lo + Int(((slotY(lo) - y) / M.pitch).rounded())))
            if target != current {
                slots.remove(at: current)
                slots.insert(button, at: target)
                current = target
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = MediaRailStyle.reorderSlideDuration
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    for (slot, other) in slots.enumerated() where other !== button {
                        other.animator().frame.origin.y = slotY(slot)
                    }
                }
            }
            if next.type == .leftMouseUp { break }
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = MediaRailStyle.reorderSnapDuration
            button.animator().frame.origin.y = slotY(current)
        }
        buttons = [buttons[0]] + slots
        reordering = false
        model.replaceOrder(slots.compactMap(\.item))
    }

    override func layout() {
        super.layout()
        guard !reordering, !animatingDevicePresence else { return }
        typealias M = MediaRailMetrics
        let x = (bounds.width - M.button) / 2
        let top = deviceButtonY
        for (index, button) in buttons.enumerated() {
            let y = index == 0 ? top : slotY(index - 1)
            button.frame = NSRect(x: x, y: y, width: M.button, height: M.button)
        }
        buttons[0].isHidden = devices.isEmpty
        buttons[0].alphaValue = devices.isEmpty ? 0 : 1
        moreButton.frame = NSRect(x: x, y: slotY(buttons.count - 1), width: M.button, height: M.button)
        let dividers = dividerFrames(x: x)
        separator.frame = dividers.device
        separator.isHidden = devices.isEmpty
        separator.alphaValue = devices.isEmpty ? 0 : 1
        extrasSeparator.frame = dividers.extras
    }
}
#endif
