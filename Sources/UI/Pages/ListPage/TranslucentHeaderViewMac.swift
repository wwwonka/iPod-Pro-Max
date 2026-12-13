#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import Foundation
import iPodKit
import MediaKit
import SwiftCrossUI

/// Translucent table column header matching the frosted surface instead of an opaque system bar.
final class TranslucentHeaderView: NSTableHeaderView {
    private final class PassThroughGlass: NSVisualEffectView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    private final class PassThroughTint: NSBox {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    private final class HeaderLabelsView: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func draw(_ dirtyRect: NSRect) {
            guard let header = superview as? NSTableHeaderView, let table = header.tableView else { return }
            let count = table.tableColumns.count
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let dividerColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.12 : 0.10)
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            for col in 0..<count {
                let tableColumn = table.tableColumns[col]
                guard !tableColumn.isHidden else { continue }
                let rect = header.headerRect(ofColumn: col)
                guard !rect.isEmpty, rect.intersects(dirtyRect) else { continue }
                if let index = Int(tableColumn.identifier.rawValue), columns.indices.contains(index),
                   columns[index].id == "favorite" || columns[index].id == "sync" {
                    continue
                }
                let padded = rect.insetBy(dx: 6, dy: 0)
                let font = tableColumn.headerCell.font ?? NSFont.systemFont(ofSize: 11, weight: .medium)
                let textHeight = ceil(font.ascender - font.descender)
                paragraph.alignment = (Int(tableColumn.identifier.rawValue).flatMap { columns.indices.contains($0) ? columns[$0].id : nil } == "time") ? .right : .left
                let centered = NSRect(x: padded.minX,
                                      y: rect.minY + ((rect.height - textHeight) / 2).rounded(),
                                      width: max(0, padded.width),
                                      height: textHeight)
                (tableColumn.title as NSString).draw(in: centered, withAttributes: [
                    .font: font,
                    .foregroundColor: NSColor.secondaryLabelColor,
                    .paragraphStyle: paragraph,
                ])
                if col < count - 1 {
                    dividerColor.setFill()
                    NSRect(x: rect.maxX - 0.5, y: 6, width: 1, height: max(0, bounds.height - 12)).fill()
                }
            }
            NSColor.white.withAlphaComponent(isDark ? 0.16 : 0.30).setFill()
            NSRect(x: 0, y: 0, width: bounds.width, height: 0.5).fill()
            dividerColor.setFill()
            NSRect(x: 0, y: bounds.height - 0.5, width: bounds.width, height: 0.5).fill()
        }
    }
    private let glass = PassThroughGlass()
    private let tint = PassThroughTint()
    private let labels = HeaderLabelsView()
    private let contactShadow = GlassHeaderShadow()
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        glass.material = .underWindowBackground
        glass.blendingMode = .behindWindow
        glass.state = .active
        addSubview(glass)
        tint.boxType = .custom
        tint.borderWidth = 0
        tint.fillColor = GlassDepth.tintColor(for: .elevatedContent)
        addSubview(tint)
        addSubview(labels)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isOpaque: Bool { false }
    override func draw(_ dirtyRect: NSRect) {}
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        placeContactShadow()
    }
    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        placeContactShadow()
    }
    override func viewDidHide() { super.viewDidHide(); contactShadow.isHidden = true }
    override func viewDidUnhide() { super.viewDidUnhide(); placeContactShadow() }
    private func placeContactShadow() {
        guard window != nil, let scroll = enclosingScrollView else {
            contactShadow.removeFromSuperview()
            return
        }
        if contactShadow.superview !== scroll {
            contactShadow.removeFromSuperview()
            contactShadow.wantsLayer = true
            scroll.addSubview(contactShadow, positioned: .above, relativeTo: nil)
        }
        let headerRect = convert(bounds, to: scroll)
        let content = scroll.contentView.frame
        let height: CGFloat = 8
        let y = scroll.isFlipped ? headerRect.maxY : headerRect.minY - height
        let rect = NSRect(x: content.minX, y: y, width: content.width, height: height)
        if contactShadow.frame != rect { contactShadow.frame = rect }
        contactShadow.isHidden = isHiddenOrHasHiddenAncestor || bounds.height <= 0
    }
    override func setNeedsDisplay(_ invalidRect: NSRect) {
        super.setNeedsDisplay(invalidRect)
        labels.needsDisplay = true
    }
    override func layout() {
        super.layout()
        glass.frame = bounds
        tint.frame = bounds
        labels.frame = bounds
        labels.needsDisplay = true
        placeContactShadow()
    }
}
#endif
