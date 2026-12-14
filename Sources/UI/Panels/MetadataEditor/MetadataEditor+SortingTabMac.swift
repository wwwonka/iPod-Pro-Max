#if canImport(AppKitBackend)
import AppKit
import AppLogic

extension MetadataEditorWindowController {
    func buildSortingTab() -> NSView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        sortingScrollView = scroll

        let container = FlippedView()
        container.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false

        let suggestedFields: [(NSTextField, KeyPath<MetadataSuggestions, [String]>)] = [
            (sortNameField, \.titles),
            (sortAlbumField, \.albums),
            (sortAlbumArtistField, \.albumArtists),
            (sortArtistField, \.artists),
            (sortComposerField, \.composers),
        ]
        for (field, kp) in suggestedFields {
            autocompleteController.register(field) { [weak self] in
                self?.cachedSuggestions?[keyPath: kp] ?? []
            }
        }
        for field in [sortNameAsField, sortAlbumAsField, sortAlbumArtistAsField, sortArtistAsField, sortComposerAsField] {
            NotificationCenter.default.addObserver(self, selector: #selector(textDidChangeNotification(_:)), name: NSControl.textDidChangeNotification, object: field)
        }

        let pairs: [(String, NSTextField, NSTextField)] = [
            ("name", sortNameField, sortNameAsField),
            ("album", sortAlbumField, sortAlbumAsField),
            ("album artist", sortAlbumArtistField, sortAlbumArtistAsField),
            ("artist", sortArtistField, sortArtistAsField),
            ("composer", sortComposerField, sortComposerAsField),
        ]
        for (index, pair) in pairs.enumerated() {
            stack.addArrangedSubview(formRow(pair.0, field: pair.1))
            stack.addArrangedSubview(formRow("sort as", field: pair.2))
            if index < pairs.count - 1 {
                let sep = NSBox()
                sep.boxType = .separator
                sep.translatesAutoresizingMaskIntoConstraints = false
                stack.addArrangedSubview(sep)
                sep.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            }
        }

        container.addSubview(stack)
        scroll.documentView = container
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 4),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -8),
            container.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ])
        return scroll
    }
}
#endif
