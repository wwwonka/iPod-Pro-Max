#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import Foundation
import SwiftCrossUI

final class MediaRailView: NSView, NSMenuDelegate {
    var animateDeviceChanges = true
    var devices: [String] = [] {
        didSet {
            guard devices.isEmpty != oldValue.isEmpty else { return }
            if animateDeviceChanges {
                animateDevicePresence(visible: !devices.isEmpty)
            } else {
                animatingDevicePresence = false
                needsLayout = true
            }
        }
    }
    var onSelect: (SidebarItem) -> Void = { _ in }
    var mountPoints: [String: URL] = [:]
    var onEject: (String) -> Void = { _ in }
    private var buttons: [RailButton] = []
    /// Main sections the user took off the rail; the empty space's menu brings them back.
    private var hiddenItems = RailOrder.hidden
    /// What the rail shows under the iPod, in order: the libraries and the extra sections pinned to it.
    private var railItems = RailOrder.ordered
    /// Under the libraries: a menu of the sections that aren't shown in the rail.
    private let moreButton = RailButton(title: "", target: nil, action: nil)
    private var lastSelection: SidebarItem = .music
    private let separator = NSView()
    /// Between the main sections and the pinned extras.
    private let extrasSeparator = NSView()
    private var reordering = false
    private var animatingDevicePresence = false
    private var menuClosedAt = Date.distantPast
    private var extrasPopover: ExtrasPopover?
    /// A context menu opening here takes the place of the button's name, which fades as the Dock's does.
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        RailLabel.shared.fadeOut()
    }
    /// The empty space's menu: what concerns the whole rail. "Show Hidden Sections" only when one is
    /// hidden; "Reset Order" dimmed when the order is already the default one.
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        if !hiddenItems.isEmpty {
            let show = NSMenuItem(title: "Show Hidden Sections", action: nil, keyEquivalent: "")
            let sub = NSMenu()
            for item in SidebarItem.library where hiddenItems.contains(item) {
                let row = NSMenuItem(title: item.railName, action: #selector(showHiddenSection(_:)), keyEquivalent: "")
                row.target = self; row.representedObject = item
                sub.addItem(row)
            }
            show.submenu = sub
            menu.addItem(show)
            menu.addItem(.separator())
        }
        let reset = NSMenuItem(title: "Reset Order", action: #selector(resetOrder(_:)), keyEquivalent: "")
        reset.target = self
        reset.isEnabled = railItems != RailOrder.defaultOrder(of: railItems)
        menu.autoenablesItems = false
        menu.addItem(reset)
        return menu
    }
    private var dropActive = false
    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.string])
        buttons = [makeButton(for: nil)] + railItems.map { makeButton(for: $0) }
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
        moreButton.target = self; moreButton.action = #selector(showMoreSections(_:))
        moreButton.image = systemSymbol("ellipsis", description: "More sections", pointSize: MediaRailMetrics.symbolSize)
        moreButton.tag = -1
        moreButton.litOnClick = false
        // No name label: the menu itself opens when the pointer rests on the button.
        moreButton.onHoverRest = { [weak self] in
            guard let self else { return }
            self.showMoreSections(self.moreButton)
        }
        moreButton.setAccessibilityLabel("More sections")
        addSubview(moreButton)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// A rail button: the iPod's when `item` is nil.
    private func makeButton(for item: SidebarItem?) -> RailButton {
        let title = item?.railName ?? "Connected iPods"
        let button = RailButton(title: "", target: self, action: #selector(selectMedia(_:)))
        // Every glyph, the iPod's included, is drawn at the same point size.
        // (A configuration replaces the previous one, so the size is part of each.)
        let size: CGFloat = switch item {
        case .music: MediaRailMetrics.musicSymbolSize
        case .podcasts: MediaRailMetrics.podcastsSymbolSize
        case .photos, .games: MediaRailMetrics.wideSymbolSize
        default: MediaRailMetrics.symbolSize
        }
        let maxWidth = item == .photos || item == .games
            ? MediaRailMetrics.wideGlyphMaxWidth : MediaRailMetrics.glyphMaxWidth
        if #available(macOS 11, *) {
            let name = item?.icon ?? "ipod"
            let base = customSymbols[name] != nil ? systemSymbol(name, description: title, pointSize: size)
                : NSImage(systemSymbolName: name, accessibilityDescription: title)
            // Glyphs differ a lot in width (photos, video and games are much wider than the
            // others): the wide ones are drawn smaller, so every button looks as wide as the rest.
            var drawSize = size
            if customSymbols[name] == nil, let natural = base?.withSymbolConfiguration(.init(pointSize: size, weight: .regular))?.size.width,
               natural > maxWidth {
                drawSize = size * maxWidth / natural
            }
            let sized = NSImage.SymbolConfiguration(pointSize: drawSize, weight: .regular)
            if #available(macOS 13, *) {
                // One color (the iPod's symbol is multicolor by default).
                button.symbolImage = base?.withSymbolConfiguration(sized.applying(.preferringMonochrome()))
            } else {
                button.symbolImage = base?.withSymbolConfiguration(sized)
            }
        }
        if button.symbolImage == nil { button.title = title }
        button.label = title
        button.item = item
        if let item {
            button.onReorder = { [weak self] in self?.reorder($0) }
            // A main section can be hidden from its context menu.
            if SidebarItem.library.contains(item) {
                let menu = NSMenu()
                let hide = NSMenuItem(title: "Hide \u{201C}\(title)\u{201D}", action: #selector(hideSection(_:)), keyEquivalent: "")
                hide.target = self; hide.representedObject = item
                menu.addItem(hide)
                button.menu = menu
            }
            // A pinned extra section can be taken off the rail from its context menu.
            if SidebarItem.otherSections.contains(item) {
                let menu = NSMenu()
                let unpin = NSMenuItem(title: "Unpin from Sidebar", action: #selector(unpinSection(_:)), keyEquivalent: "")
                unpin.target = self; unpin.representedObject = item
                menu.addItem(unpin)
                button.menu = menu
            }
        }
        button.setAccessibilityLabel(title)
        return button
    }

    /// The "…" sections menu is a size up from the system's (13 pt); context menus keep the system size.
    private static let menuFontSize: CGFloat = 15

    private func rebuildButtons() {
        buttons.dropFirst().forEach { $0.removeFromSuperview() }
        buttons = [buttons[0]] + railItems.map { makeButton(for: $0) }
        buttons.dropFirst().forEach(addSubview)
        needsLayout = true
        show(lastSelection)
    }

    /// Pins an extra section at the bottom of the rail's extras, or takes it off.
    private func setPinned(_ item: SidebarItem, _ pinned: Bool) {
        guard railItems.contains(item) != pinned else { return }
        typealias M = MediaRailMetrics
        if pinned {
            // The new button appears (the symbol's "appear" effect) where the "..." button was, which slides down.
            railItems.append(item)
            let button = makeButton(for: item)
            buttons.append(button)
            addSubview(button)
            button.frame = NSRect(x: (bounds.width - M.button) / 2, y: slotY(buttons.count - 2), width: M.button, height: M.button)
            button.layoutSubtreeIfNeeded()
            button.playAppear()
            slideButtonsIntoPlace()
        } else if let button = buttons.first(where: { $0.item == item }) {
            railItems.removeAll { $0 == item }
            buttons.removeAll { $0 === button }
            // The others close the gap at once, as they make room when a section is pinned.
            slideButtonsIntoPlace()
            button.playDisappear { button.removeFromSuperview() }
        }
        RailOrder.save(railItems)
        show(lastSelection)
    }

    private func slideButtonsIntoPlace() {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            for (index, button) in buttons.enumerated() where index > 0 { button.animator().frame.origin.y = slotY(index - 1) }
            moreButton.animator().frame.origin.y = slotY(buttons.count - 1)
        }
    }

    @objc private func unpinSection(_ sender: NSMenuItem) {
        if let item = sender.representedObject as? SidebarItem { setPinned(item, false) }
    }

    /// Puts the libraries back in their default order and the pinned extras in theirs.
    @objc private func resetOrder(_ sender: Any?) {
        railItems = RailOrder.defaultOrder(of: railItems)
        RailOrder.save(railItems)
        rebuildButtons()
    }

    /// The section on screen: the one just chosen by a swipe or the page dots, before the selection catches up.
    private var pendingSection: SidebarItem?
    private var currentSection: SidebarItem? { pendingSection ?? lastSelection.media }

    /// The rail section `step` places after (or before) the current one, in the rail's order; nil at either end.
    func section(steppedBy step: Int) -> SidebarItem? {
        let all = sections
        guard let current = currentSection, let index = all.firstIndex(of: current) else { return nil }
        let next = index + step
        return all.indices.contains(next) ? all[next] : nil
    }
    /// A swipe is landing on `item`: the rail treats it as current already.
    func expectSection(_ item: SidebarItem) { pendingSection = item }
    func selectSection(_ item: SidebarItem) {
        pendingSection = item
        onSelect(item)
    }
    /// The current section's place among the rail's sections, for the sidebar's page dots.
    var sectionPosition: (index: Int, count: Int)? {
        let all = sections
        guard let current = currentSection, let index = all.firstIndex(of: current) else { return nil }
        return (index, all.count)
    }
    /// The pages a swipe turns through: the rail's sections.
    var sections: [SidebarItem] {
        let device = (Self.swipesToDevice && !devices.isEmpty) ? [SidebarItem.device(devices.first!)] : []
        return device + railItems
    }
    /// Off for now: the swipe from the sidebar to the iPod page (frame fill, sink, page picture in
    /// SidebarSectionSwipeMac/WindowChromeMac) is kept intact; set to true to bring it back.
    static let swipesToDevice = false

    // MARK: Swipe plate
    // During a swipe one plate, the rail's own, travels between the buttons; theirs stay hidden until
    // it has landed and the selection has caught up, so there's never more than one on screen.
    private var swipePlate: CALayer?
    private var plateLanded = false
    private var plateGeneration = 0
    private func button(for item: SidebarItem?) -> RailButton? {
        if case .device = item { return buttons.first }
        return item.flatMap { item in buttons.first { $0.item == item } }
    }

    private func makePlate() -> CALayer? {
        if let swipePlate { return swipePlate }
        guard let layer, let home = button(for: currentSection) else { return nil }
        let plate = CALayer()
        plate.cornerRadius = MediaRailMetrics.cornerRadius
        let saved = NSAppearance.current; NSAppearance.current = effectiveAppearance
        plate.backgroundColor = RailButton.overlay(0.065).cgColor
        NSAppearance.current = saved
        plate.actions = ["position": NSNull(), "bounds": NSNull()]
        plate.frame = home.frame
        layer.insertSublayer(plate, at: 0)
        buttons.forEach { $0.plateHidden = true }
        swipePlate = plate
        return plate
    }

    /// `progress` from 0 (on the current section) to 1 (on `target`); with no target, a small nudge `step`-ward.
    func previewSwipe(toward target: SidebarItem?, step: Int, progress: CGFloat) {
        guard let plate = makePlate(), let home = button(for: currentSection) else { return }
        plateLanded = false
        plateGeneration += 1
        plate.removeAnimation(forKey: "glide")
        var frame = home.frame
        if let to = button(for: target) {
            frame.origin.y += (to.frame.minY - home.frame.minY) * progress
        } else {
            frame.origin.y += (isFlipped ? 1 : -1) * CGFloat(step) * 6 * progress
        }
        plate.frame = frame
    }

    /// The plate glides onto `item`'s button (or back home).
    func endSwipePreview(landingOn item: SidebarItem?) {
        guard let plate = makePlate() else { return }
        let target = button(for: item ?? currentSection)?.frame ?? plate.frame
        let spring = CASpringAnimation(keyPath: "position")
        spring.damping = 22; spring.stiffness = 320
        spring.fromValue = plate.presentation()?.position ?? plate.position
        spring.toValue = CGPoint(x: target.midX, y: target.midY)
        spring.duration = min(spring.settlingDuration, 0.5)
        plateLanded = false
        CATransaction.begin()
        plateGeneration += 1
        let generation = plateGeneration
        CATransaction.setCompletionBlock { [weak self] in
            // A newer swipe took the plate over: not landed.
            guard let self, generation == self.plateGeneration else { return }
            self.plateLanded = true
            self.handBackPlate()
        }
        plate.position = CGPoint(x: target.midX, y: target.midY)
        plate.add(spring, forKey: "glide")
        CATransaction.commit()
    }

    /// Once landed on the selected section, the buttons draw their plates again.
    private func handBackPlate() {
        guard plateLanded, pendingSection == nil, let plate = swipePlate else { return }
        swipePlate = nil
        buttons.forEach { $0.plateHidden = false }
        plate.removeFromSuperlayer()
    }

    /// Takes a main section off the rail; the last one stays. Its page, if open, gives way to the first.
    @objc private func hideSection(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? SidebarItem, libraryCount > 1,
              let button = buttons.first(where: { $0.item == item }) else { return }
        railItems.removeAll { $0 == item }
        hiddenItems.append(item)
        buttons.removeAll { $0 === button }
        slideButtonsIntoPlace()
        button.playDisappear { button.removeFromSuperview() }
        RailOrder.save(railItems)
        RailOrder.saveHidden(hiddenItems)
        if lastSelection.media == item, let first = railItems.first { onSelect(first) } else { show(lastSelection) }
    }

    @objc private func showHiddenSection(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? SidebarItem else { return }
        hiddenItems.removeAll { $0 == item }
        railItems = RailOrder.showing(item, in: railItems)
        RailOrder.save(railItems)
        RailOrder.saveHidden(hiddenItems)
        rebuildButtons()
    }

    // MARK: The iPod button's menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard menu === buttons.first?.menu else { return }
        if devices.count == 1, let id = devices.first {
            addDeviceItems(for: id, to: menu)
        } else {
            // Several iPods: one submenu each, under its name.
            for id in devices {
                let row = NSMenuItem(title: ConnectedDeviceTitles.names[id] ?? "iPod", action: nil, keyEquivalent: "")
                let sub = NSMenu()
                sub.autoenablesItems = false
                addDeviceItems(for: id, to: sub)
                row.submenu = sub
                menu.addItem(row)
            }
        }
    }

    private func addDeviceItems(for id: String, to menu: NSMenu) {
        func add(_ title: String, _ action: Selector?, enabled: Bool = true) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self; item.representedObject = id; item.isEnabled = enabled
            menu.addItem(item)
        }
        // A full sync isn't there yet (the iPod page's Sync button is dimmed too).
        add("Sync", nil, enabled: false)
        add("Reveal in Finder", #selector(revealDevice(_:)), enabled: mountPoints[id] != nil)
        add("Get Info", #selector(showDeviceInfo(_:)))
        menu.addItem(.separator())
        add("Eject", #selector(ejectDevice(_:)))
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

    func show(_ selection: SidebarItem) {
        lastSelection = selection
        if pendingSection == selection.media { pendingSection = nil }
        defer { handBackPlate() }
        buttons[0].isEnabled = !devices.isEmpty
        // The iPod button is named after the iPod itself.
        let current: String? = { if case .device(let id) = selection, devices.contains(id) { return id }; return devices.first }()
        buttons[0].label = current.flatMap { ConnectedDeviceTitles.names[$0] } ?? "iPod"
        for (index, button) in buttons.enumerated() {
            let selected: Bool
            if index == 0 { if case .device = selection { selected = true } else { selected = false } }
            // Every page of a section (Soundtracks, TV Shows, a playlist…) lights the section's button.
            else { selected = selection.media == button.item }
            button.isCurrent = selected
            button.isDropTarget = index == 0 && dropActive
        }
        // The ellipsis is a menu command, not the persistent representation of an unpinned page:
        // once a section is chosen, its pressed highlight must be allowed to fade away.
        moreButton.isCurrent = false
    }

    // MARK: Dropping tracks on the iPod

    /// The iPod a drop would go to: the open one, else the first, when the pointer is on the iPod button.
    private func dropTarget(for sender: any NSDraggingInfo) -> String? {
        guard !devices.isEmpty else { return nil }
        let pasteboardPayload = musicDragPayload(in: sender.draggingPasteboard)
        guard let pasteboardPayload, pasteboardPayload == TrackDrag.payload,
              !TrackDrag.ids.isEmpty || !TrackDrag.gameFiles.isEmpty else { return nil }
        let point = convert(sender.draggingLocation, from: nil)
        guard buttons[0].frame.insetBy(dx: -8, dy: -8).contains(point) else { return nil }
        if case .device(let id) = lastSelection, devices.contains(id) { return id }
        return devices.first
    }
    private func setDropActive(_ active: Bool) {
        guard dropActive != active else { return }
        dropActive = active
        show(lastSelection)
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
        guard MusicTransfer.shared.acceptingDrops, !devices.isEmpty,
              let button = buttons.first, !button.isHidden else { return nil }
        let pt = button.convert(pointInWindow, from: nil)
        return button.hitBounds.contains(pt) ? devices.first : nil
    }

    func setExternalDropActive(_ active: Bool) {
        setDropActive(active)
    }
    // MARK: Reordering the library buttons

    private var libraryCount: Int { railItems.filter { SidebarItem.library.contains($0) }.count }

    /// Where the button in `slot` sits. With no iPod, the libraries occupy the rail's first slot;
    /// connecting one inserts its button and separator above them.
    private func slotY(_ slot: Int) -> CGFloat {
        typealias M = MediaRailMetrics
        let gap = slot >= libraryCount ? M.separatorExtra : 0
        let deviceGap = devices.isEmpty ? 0 : M.pitch + M.separatorExtra
        return bounds.height - titleBarHeight - M.topGap - M.button - deviceGap - CGFloat(slot) * M.pitch - gap
    }

    /// A newly mounted iPod drops in from the top edge while the library buttons make room and the
    /// separator fades in. Unmounting performs the inverse. The volume watcher drives this once per
    /// real change; no animation or timer exists while the app is idle.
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
        let top = bounds.height - titleBarHeight - M.topGap - M.button
        let aboveRail = bounds.height - titleBarHeight
        let deviceFrame = NSRect(x: x, y: top, width: M.button, height: M.button)
        let hiddenDeviceFrame = NSRect(x: x, y: aboveRail, width: M.button, height: M.button)
        let separatorFrame = NSRect(x: x + 4, y: bounds.height - M.deviceDividerTop,
                                    width: M.button - 8, height: 1)
        let lastMain = slotY(max(libraryCount - 1, 0)), firstExtra = slotY(libraryCount)
        let extrasFrame = NSRect(x: x + 4, y: (lastMain + firstExtra + M.button) / 2,
                                 width: M.button - 8, height: 1)
        animatingDevicePresence = true
        if visible {
            buttons[0].isHidden = false
            buttons[0].frame = hiddenDeviceFrame
            buttons[0].alphaValue = 0
            separator.isHidden = false
            separator.frame = separatorFrame
            separator.alphaValue = 0
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = visible ? 0.25 : 0.2
            context.timingFunction = CAMediaTimingFunction(name: visible ? .easeOut : .easeInEaseOut)
            buttons[0].animator().frame = visible ? deviceFrame : hiddenDeviceFrame
            buttons[0].animator().alphaValue = visible ? 1 : 0
            separator.animator().frame = separatorFrame
            separator.animator().alphaValue = visible ? 1 : 0
            for (index, button) in buttons.enumerated() where index > 0 {
                button.animator().frame.origin.y = slotY(index - 1)
            }
            moreButton.animator().frame.origin.y = slotY(buttons.count - 1)
            extrasSeparator.animator().frame = extrasFrame
        }, completionHandler: { [weak self] in
            guard let self else { return }
            self.buttons[0].isHidden = !visible
            self.separator.isHidden = !visible
            self.animatingDevicePresence = false
            self.needsLayout = true
        })
    }

    /// Runs until the mouse is released: the button follows the pointer along the rail, the others
    /// slide out of its way, and the new order is saved.
    private func reorder(_ button: RailButton) {
        guard let window, buttons.count > 2 else { return }
        typealias M = MediaRailMetrics
        var slots = Array(buttons.dropFirst())
        guard var current = slots.firstIndex(of: button) else { return }
        // A button moves within its own group: the main sections or the extras.
        let isExtra = current >= libraryCount
        let lo = isExtra ? libraryCount : 0
        let hi = isExtra ? slots.count - 1 : libraryCount - 1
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
                    context.duration = 0.2
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    for (slot, other) in slots.enumerated() where other !== button {
                        other.animator().frame.origin.y = slotY(slot)
                    }
                }
            }
            if next.type == .leftMouseUp { break }
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            button.animator().frame.origin.y = slotY(current)
        }
        buttons = [buttons[0]] + slots
        reordering = false
        railItems = slots.compactMap(\.item)
        RailOrder.save(railItems)
    }

    override func layout() {
        super.layout()
        guard !reordering, !animatingDevicePresence else { return }
        typealias M = MediaRailMetrics
        let x = (bounds.width - M.button) / 2
        let top = bounds.height - titleBarHeight - M.topGap - M.button
        for (index, button) in buttons.enumerated() {
            // The iPod sits at the top, under the title bar; a thin line separates it from the libraries.
            let y = index == 0 ? top : slotY(index - 1)
            button.frame = NSRect(x: x, y: y, width: M.button, height: M.button)
        }
        buttons[0].isHidden = devices.isEmpty
        buttons[0].alphaValue = devices.isEmpty ? 0 : 1
        moreButton.frame = NSRect(x: x, y: slotY(buttons.count - 1), width: M.button, height: M.button)
        separator.frame = NSRect(x: x + 4, y: bounds.height - M.deviceDividerTop, width: M.button - 8, height: 1)
        separator.isHidden = devices.isEmpty
        separator.alphaValue = devices.isEmpty ? 0 : 1
        // Between the last main section and the first extra (or the "…" button).
        let lastMain = slotY(max(libraryCount - 1, 0)), firstExtra = slotY(libraryCount)
        extrasSeparator.frame = NSRect(x: x + 4, y: (lastMain + firstExtra + M.button) / 2, width: M.button - 8, height: 1)
    }
    @objc private func selectMedia(_ sender: NSButton) {
        if let item = (sender as? RailButton)?.item { onSelect(item); return }
        if devices.count == 1, let id = devices.first { onSelect(.device(id)); return }
        let menu = NSMenu()
        for (index, id) in devices.enumerated() {
            let item = NSMenuItem(title: ConnectedDeviceTitles.names[id] ?? "iPod", action: #selector(selectDevice(_:)), keyEquivalent: "")
            item.tag = index; item.target = self; menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: sender.frame.maxX, y: sender.frame.midY), in: self)
        // Dismissed without choosing: the iPod button doesn't stay lit.
        (sender as? RailButton)?.endHover()
    }
    @objc private func showMoreSections(_ sender: NSButton) {
        // Already open, or a click that closed it (pointer still on the button) must not reopen it.
        guard extrasPopover == nil, Date().timeIntervalSince(menuClosedAt) > 0.3, let window else { return }
        // Every extra section, each with a small pin at its right: outline when it isn't on the
        // rail, filled once it is (clicking it adds the section at the bottom of the rail's extras).
        let font = NSFont.menuFont(ofSize: Self.menuFontSize)
        let widest = SidebarItem.otherSections.map { ($0.railName as NSString).size(withAttributes: [.font: font]).width }.max() ?? 80
        var rows: [ExtraMenuRow] = []
        for section in SidebarItem.otherSections {
            let row = ExtraMenuRow(section: section, pinned: railItems.contains(section), fontSize: Self.menuFontSize,
                                   titleWidth: ceil(widest))
            row.onOpen = { [weak self] in
                self?.extrasPopover?.dismiss(fade: false)
                self?.onSelect(section)
            }
            row.onTogglePin = { [weak self] pinned in self?.setPinned(section, pinned) }
            rows.append(row)
        }
        RailLabel.shared.hide()
        let popover = ExtrasPopover(rows: rows, anchor: window.convertToScreen(sender.convert(sender.bounds, to: nil)))
        extrasPopover = popover
        // The button lights up as the menu appears, as if it had been clicked, and goes out as the
        // menu starts to leave (not once it is gone).
        let railButton = sender as? RailButton
        railButton?.menuOpen = true
        popover.onDismiss = { [weak self] in
            railButton?.menuOpen = false
            railButton?.endHover()
            self?.menuClosedAt = Date()
            self?.extrasPopover = nil
        }
        popover.show()
    }
    @objc private func selectDevice(_ sender: NSMenuItem) {
        if devices.indices.contains(sender.tag) { onSelect(.device(devices[sender.tag])) }
    }
}
#endif
