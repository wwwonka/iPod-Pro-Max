public enum MetadataEditorTab: Int, CaseIterable, Sendable {
    case details, artwork, lyrics, options, sorting, file

    public var title: String {
        switch self {
        case .details: "Details"
        case .artwork: "Artwork"
        case .lyrics: "Lyrics"
        case .options: "Options"
        case .sorting: "Sorting"
        case .file: "File"
        }
    }
}

public enum MetadataEditorPresentation {
    public static let autoFillMetadata = "Auto-Fill Metadata"
    public static let findArtwork = "Find Album Art Online"
    public static let chooseArtwork = "Choose Artwork File…"
    public static let customLyrics = "Custom Lyrics"
    public static let cancel = "Cancel"
    public static let confirm = "OK"
    public static let showComposer = "Show composer in all views"
    public static let compilation = "Album is a compilation of songs by various artists"
    public static let reset = "Reset"
    public static let rememberPosition = "Remember playback position"
    public static let skipShuffling = "Skip when shuffling"
    public static let noVolumeAdjustment = "None"
    public static let lookupMetadata = "Lookup Metadata"

    public enum LookupHint: Equatable, Sendable {
        case metadata, lyrics, extended

        public var accessibilityLabel: String {
            switch self {
            case .metadata: MetadataEditorPresentation.lookupMetadata
            case .lyrics: "Fetch Lyrics"
            case .extended: "Extended Lookup"
            }
        }

        public var hoverText: String {
            self == .metadata ? MetadataEditorPresentation.autoFillMetadata : accessibilityLabel
        }
    }

    public static func lookupHint(
        tab: MetadataEditorTab,
        optionPressed: Bool,
        isKeyWindow: Bool,
        editsSeveralTracks: Bool
    ) -> LookupHint {
        if optionPressed && isKeyWindow && !editsSeveralTracks { return .extended }
        return tab == .lyrics ? .lyrics : .metadata
    }
}
