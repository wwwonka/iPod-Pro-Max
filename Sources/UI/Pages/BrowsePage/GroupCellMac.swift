#if canImport(AppKitBackend)
import AppKit
import AppLogic
import Foundation

extension GroupList {
    /// A round cover (or all-items symbol) and the group's name, with an optional subtitle.
    final class GroupCell: NSTableCellView {
        let avatar = GroupAvatarView()
        let name = NSTextField(labelWithString: "")
        let badge = NSImageView()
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

        func showGroup(_ group: NamedGroup, sectionIcon: String? = nil, favoriteIcon: FavoriteIcon = .heart) {
            avatar.sectionIcon = sectionIcon
            badge.image = group.isFavoriteArtist ? systemSymbol(favoriteIcon.filled, pointSize: 11) : nil
            badge.isHidden = !group.isFavoriteArtist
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
                avatar.showPhoto(nil)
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
            badge.contentTintColor = .controlAccentColor
            badge.translatesAutoresizingMaskIntoConstraints = false
            badge.setContentCompressionResistancePriority(.required, for: .horizontal)
            addSubview(badge)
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
                badge.leadingAnchor.constraint(equalTo: name.trailingAnchor, constant: 4),
                badge.centerYAnchor.constraint(equalTo: name.centerYAnchor),
                badge.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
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
