import AppLogic
import MacTheme

extension TrackColumn {
    /// In points for fixed columns, otherwise a share of the remaining width.
    var width: Double {
        switch id {
        case "favorite", "sync": TrackTableGeometry.controlSize
        case "number": 36
        case "title": 0.4
        case "artist", "album", "albumArtist", "composer": 0.3
        case "genre": 0.2
        case "discNumber": 48
        case "trackCount", "discCount": 88
        case "compilation", "lyrics": 84
        case "section": 100
        case "rating": 88
        case "comment", "grouping": 0.3
        case "bpm", "year", "time": 56
        case "bitrate": 88
        case "size": 80
        case "kind": 100
        case "dateAdded", "dateModified": 96
        case "status": 84
        default: 150
        }
    }

    private static let defaultTextBudget = 1000.0
    private static let flexibleShare = 1 - trackColumns
        .filter { $0.sortKind != nil && !$0.optional && $0.width >= 1 }
        .reduce(0) { $0 + $1.width } / defaultTextBudget

    var layoutColumn: TrackColumnLayout.Column {
        let limits: ClosedRange<Double>
        switch id {
        case "title": limits = 88 ... .greatestFiniteMagnitude
        case "artist", "album", "albumArtist", "genre", "composer", "comment", "grouping": limits = 64 ... 800
        case "number": limits = 28 ... 100
        case "trackCount", "discCount": limits = 48 ... 140
        case "dateAdded", "dateModified": limits = 80 ... 200
        default: limits = 42 ... 140
        }
        // The standard columns' weights sum to one, hidden ones included; optional columns come on top.
        return .init(id: id, limits: limits, weight: width < 1 ? width * Self.flexibleShare : width / Self.defaultTextBudget)
    }
}
