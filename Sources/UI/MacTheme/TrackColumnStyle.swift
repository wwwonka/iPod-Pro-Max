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
}
