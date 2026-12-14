#if canImport(AppKitBackend)
import AppKit
import AppLogic
import MacTheme

// MARK: Shared drawing

@MainActor
enum PageStyle {
    static func color(_ tone: PageTone) -> NSColor {
        switch tone {
        case .accent: return .controlAccentColor
        case .purple: return .systemPurple
        case .orange: return .systemOrange
        case .pink: return .systemPink
        case .green: return .systemGreen
        case .gray: return NSColor.systemGray.withAlphaComponent(PageControlStyle.grayOpacity)
        case .red: return .systemRed
        case .free: return NSColor.secondaryLabelColor.withAlphaComponent(PageControlStyle.freeOpacity)
        }
    }
    static func label(_ text: String, size: CGFloat = PageControlStyle.titleSize, weight: NSFont.Weight = .regular, color: NSColor = .labelColor) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = .systemFont(ofSize: size, weight: weight)
        field.textColor = color
        field.lineBreakMode = .byTruncatingTail
        return field
    }
    static func wrapping(_ text: String, size: CGFloat = PageControlStyle.bodySize, color: NSColor = .secondaryLabelColor) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.font = .systemFont(ofSize: size)
        field.textColor = color
        field.isSelectable = false
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }
    static func symbol(_ name: String, pointSize: CGFloat, color: NSColor) -> NSImageView {
        let view = NSImageView()
        if #available(macOS 11, *) {
            view.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
            view.symbolConfiguration = .init(pointSize: pointSize, weight: .regular)
        }
        view.contentTintColor = color
        return view
    }
    static func stack(_ views: [NSView], vertical: Bool, spacing: CGFloat, alignment: NSLayoutConstraint.Attribute? = nil) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = vertical ? .vertical : .horizontal
        stack.spacing = spacing
        stack.alignment = alignment ?? (vertical ? .leading : .centerY)
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }
    static func pin(_ content: NSView, to parent: NSView, side: CGFloat = 0, vertical: CGFloat = 0) {
        parent.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: parent.leadingAnchor, constant: side),
            content.trailingAnchor.constraint(equalTo: parent.trailingAnchor, constant: -side),
            content.topAnchor.constraint(equalTo: parent.topAnchor, constant: vertical),
            content.bottomAnchor.constraint(equalTo: parent.bottomAnchor, constant: -vertical),
        ])
    }
    /// SwiftUI's GroupBox look: a lightly filled, finely bordered rounded box.
    static func styleBox(_ view: NSView, fill: NSColor? = nil) {
        view.wantsLayer = true
        view.layer?.cornerRadius = PageControlStyle.boxRadius
        view.layer?.borderWidth = PageControlStyle.boxBorder
        // Called from `updateLayer`, where AppKit has made the view's appearance current.
        view.layer?.backgroundColor = (fill ?? NSColor.labelColor.withAlphaComponent(PageControlStyle.boxFill)).cgColor
        view.layer?.borderColor = NSColor.labelColor.withAlphaComponent(PageControlStyle.boxStroke).cgColor
    }
    static func button(_ spec: PageButton, target: AnyObject, action: Selector) -> NSButton {
        let button = NSButton(title: spec.title, target: target, action: action)
        button.bezelStyle = .rounded
        configure(button, spec)
        return button
    }
    static func configure(_ button: NSButton, _ spec: PageButton) {
        if button.title != spec.title { button.title = spec.title }
        if let icon = spec.icon, #available(macOS 11, *) {
            button.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
            button.imagePosition = .imageLeading
        } else {
            button.image = nil
        }
        button.isEnabled = spec.enabled
        button.toolTip = spec.help
        button.identifier = NSUserInterfaceItemIdentifier(spec.id)
        button.bezelColor = spec.prominent ? .controlAccentColor : nil
    }
}

/// A box whose colours follow light and dark mode.
final class PageBoxView: NSView {
    var fill: NSColor?
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { PageStyle.styleBox(self, fill: fill) }
}
#endif
