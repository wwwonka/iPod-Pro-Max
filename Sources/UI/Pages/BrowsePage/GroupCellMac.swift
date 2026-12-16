#if canImport(AppKitBackend)
import AppKit
import AppLogic
import Foundation

extension GroupList {
    /// A hairline that fades out at both ends instead of stopping square.
    final class FadedRule: NSView {
        private let gradient = CAGradientLayer()
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            gradient.startPoint = CGPoint(x: 0, y: 0.5)
            gradient.endPoint = CGPoint(x: 1, y: 0.5)
            gradient.locations = [0, 0.22, 0.78, 1]
            layer?.addSublayer(gradient)
            updateColors()
        }
        required init?(coder: NSCoder) { fatalError() }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            updateColors()
        }
        private func updateColors() {
            let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let color = (dark ? NSColor.white : NSColor.black).withAlphaComponent(dark ? 0.10 : 0.08).cgColor
            let clear = color.copy(alpha: 0) ?? NSColor.clear.cgColor
            gradient.colors = [clear, color, color, clear]
        }
        override func layout() {
            super.layout()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            gradient.frame = bounds
            CATransaction.commit()
        }
    }

    /// A round cover (or all-items symbol) and the group's name, with an optional subtitle.
    final class GroupCell: NSTableCellView {
        let avatar = GroupAvatarView()
        let name = NSTextField(labelWithString: "")
        let count = NSTextField(labelWithString: "")
        private let separator = FadedRule()
        var separatorHidden = false { didSet { separator.isHidden = separatorHidden } }
        private var photoURL: URL?
        private var hasConfiguredPhoto = false
        private var groupID: String?
        func showsGroup(_ id: String) -> Bool { groupID == id }
        private var photoTask: Task<Void, Never>?
        private var nameCenterY: NSLayoutConstraint!
        private var nameAboveSubtitle: NSLayoutConstraint!

        override var backgroundStyle: NSView.BackgroundStyle {
            didSet { avatar.emphasized = backgroundStyle == .emphasized }
        }

        func showGroup(_ group: NamedGroup) {
            let sameGroup = groupID == group.id
            groupID = group.id
            name.stringValue = group.displayName ?? group.id
            if let subtitle = group.subtitle, !subtitle.isEmpty {
                count.stringValue = subtitle
                count.isHidden = false
                nameCenterY.isActive = false
                nameAboveSubtitle.isActive = true
            } else {
                count.stringValue = ""
                count.isHidden = true
                nameAboveSubtitle.isActive = false
                nameCenterY.isActive = true
            }
            if group.isAllEntry {
                photoURL = nil
                hasConfiguredPhoto = false
                photoTask?.cancel()
                avatar.showAllEntry()
            } else {
                showPhoto(group.photo, fade: sameGroup)
            }
        }

        func showPhoto(_ url: URL?, fade: Bool = false) {
            guard !hasConfiguredPhoto || photoURL != url else { return }
            // The same artist with a new photo: the old one stays until the new one fades in.
            let replacing = fade && hasConfiguredPhoto && photoURL != nil && url != nil
            hasConfiguredPhoto = true
            photoURL = url
            photoTask?.cancel()
            let cached = url.flatMap { ThumbnailStore.shared.cached($0, pixels: 72) }
            if cached != nil || !replacing { avatar.showPhoto(cached, fade: replacing) }
            guard let url, cached == nil else { return }
            photoTask = Task { [weak self] in
                let image = await ThumbnailStore.shared.image(url, pixels: 72)
                guard !Task.isCancelled, self?.photoURL == url else { return }
                self?.avatar.showPhoto(image, fade: replacing)
            }
        }

        init(id: NSUserInterfaceItemIdentifier) {
            super.init(frame: .zero)
            identifier = id
            avatar.translatesAutoresizingMaskIntoConstraints = false
            addSubview(avatar)
            name.lineBreakMode = .byTruncatingTail
            name.font = .systemFont(ofSize: 13)
            count.lineBreakMode = .byTruncatingTail
            count.font = .systemFont(ofSize: 11)
            count.textColor = .secondaryLabelColor
            for field in [name, count] {
                field.translatesAutoresizingMaskIntoConstraints = false
                addSubview(field)
                field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            }
            separator.translatesAutoresizingMaskIntoConstraints = false
            addSubview(separator)
            nameCenterY = name.centerYAnchor.constraint(equalTo: centerYAnchor)
            nameAboveSubtitle = name.bottomAnchor.constraint(equalTo: centerYAnchor, constant: 1)
            NSLayoutConstraint.activate([
                avatar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
                avatar.centerYAnchor.constraint(equalTo: centerYAnchor),
                avatar.widthAnchor.constraint(equalToConstant: 34), avatar.heightAnchor.constraint(equalToConstant: 34),
                name.leadingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: 10),
                name.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
                nameCenterY,
                count.leadingAnchor.constraint(equalTo: name.leadingAnchor),
                count.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
                count.topAnchor.constraint(equalTo: centerYAnchor, constant: 1),
                separator.leadingAnchor.constraint(equalTo: avatar.leadingAnchor),
                separator.trailingAnchor.constraint(equalTo: trailingAnchor, constant: 0),
                separator.bottomAnchor.constraint(equalTo: bottomAnchor),
                separator.heightAnchor.constraint(equalToConstant: 1),
            ])
        }

        required init?(coder: NSCoder) { fatalError() }
    }
}
#endif
