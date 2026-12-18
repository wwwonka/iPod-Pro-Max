import AppLogic
import MacTheme

extension TrackColumn {
    /// In points for fixed columns, otherwise a share of the remaining width.
    var width: Double {
        switch id {
        case "favorite", "sync": TrackTableGeometry.controlSize
        case "number": 36
        case "title": 0.4
        case "artist", "album": 0.3
        case "year", "time": 56
        case "dateAdded": 96
        case "status": 84
        default: 150
        }
    }

    private static let defaultTextBudget = 1000.0
    private static let flexibleShare = 1 - trackColumns
        .filter { $0.sortKind != nil && $0.width >= 1 }
        .reduce(0) { $0 + $1.width } / defaultTextBudget

    var layoutColumn: TrackColumnLayout.Column {
        let limits: ClosedRange<Double>
        switch id {
        case "title": limits = 88 ... .greatestFiniteMagnitude
        case "artist", "album": limits = 64 ... 800
        case "number": limits = 28 ... 100
        case "dateAdded": limits = 80 ... 200
        default: limits = 42 ... 140
        }
        // The default text weights sum to one, including initially hidden columns.
        return .init(id: id, limits: limits, weight: width < 1 ? width * Self.flexibleShare : width / Self.defaultTextBudget)
    }
}
