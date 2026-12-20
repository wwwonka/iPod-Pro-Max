/// Text columns only, in display order. The caller has already reserved the controls and gaps.
public struct TrackColumnLayout {
    public struct Column {
        public let id: String
        public let limits: ClosedRange<Double>
        public let weight: Double

        public init(id: String, limits: ClosedRange<Double>, weight: Double) {
            self.id = id
            self.limits = limits
            self.weight = weight
        }
    }

    public let columns: [Column]
    public init(_ columns: [Column]) { self.columns = columns }

    private func weights(_ saved: [String: Double]) -> [Double] {
        columns.map { column in
            guard let value = saved[column.id], value.isFinite, value > 0, value <= 1 else { return column.weight }
            return value
        }
    }

    /// Pin saturated columns, then divide the remaining space among the others.
    /// Below the sum of minima, compress them proportionally. Title can always grow.
    public func widths(available: Double, saved: [String: Double]) -> [Double] {
        let budget = max(0, available.rounded(.down))
        let minima = columns.map { $0.limits.lowerBound }
        let minimum = minima.reduce(0, +)
        var widths = minima
        if budget < minimum {
            widths = minima.map { $0 * budget / minimum }
        } else {
            let shares = weights(saved)
            var active = Array(columns.indices)
            var remaining = budget
            while !active.isEmpty {
                let total = active.reduce(0.0) { $0 + shares[$1] }
                var sum = 0.0
                for i in active {
                    let desired = remaining * shares[i] / total
                    widths[i] = min(columns[i].limits.upperBound, max(minima[i], desired))
                    sum += widths[i]
                }
                if abs(sum - remaining) < 0.000001 { break }
                let pinMinimum = sum > remaining
                active.removeAll { i in
                    guard widths[i] == (pinMinimum ? minima[i] : columns[i].limits.upperBound) else { return false }
                    remaining -= widths[i]
                    return true
                }
            }
        }
        var used = 0.0
        return widths.map { width in
            let start = used.rounded()
            used += width
            return used.rounded() - start
        }
    }

    /// Pay for a drag with the next column first, then its neighbors if it hits a limit.
    public func resizing(_ index: Int, to target: Double, widths: [Double]) -> [Double] {
        guard columns.indices.contains(index), widths.count == columns.count,
              zip(columns, widths).allSatisfy({ $0.limits.contains($1) }) else { return widths }
        var result = widths
        let limits = columns[index].limits
        let desired = min(limits.upperBound, max(limits.lowerBound, target.rounded()))
        let neighbors = Array(columns.indices.dropFirst(index + 1)) + columns.indices.prefix(index).reversed()
        for i in neighbors {
            let delta = desired - result[index]
            if delta == 0 { break }
            let range = columns[i].limits
            result[i] = min(range.upperBound, max(range.lowerBound, widths[i] - delta))
            result[index] += widths[i] - result[i]
        }
        return result
    }

    /// Keep hidden columns' weights and the visible group's total weight intact.
    public func proportions(_ widths: [Double], preserving saved: [String: Double]) -> [String: Double] {
        let sum = widths.reduce(0, +)
        guard sum > 0, widths.count == columns.count else { return saved }
        let scale = weights(saved).reduce(0, +) / sum
        var result = saved
        for (column, width) in zip(columns, widths) { result[column.id] = width * scale }
        return result
    }
}

public enum TrackHeaderItem {
    case size(String, enabled: Bool)
    case sizeAll(String)
    case separator
    case toggle(id: String, title: String, checked: Bool, enabled: Bool)
    case restoreDefaults

    public static func menu(column: TrackColumn?, hidden: Set<String>, kind: TrackListKind = .allSongs) -> [Self] {
        [.size("Auto Size Column", enabled: column?.sortKind != nil),
         .sizeAll("Auto Size All Columns"), .separator] +
        trackColumns.filter { $0.sortKind != nil && TrackListColumns.isAvailable($0.id, for: kind) }.map {
            .toggle(id: $0.id, title: $0.menuTitle, checked: $0.locked || !hidden.contains($0.id), enabled: !$0.locked)
        } + [.separator, .restoreDefaults]
    }
}
