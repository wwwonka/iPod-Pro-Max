import Foundation

public struct TimedLyric: Equatable, Sendable {
    public var time: Double
    public var text: String
    public init(time: Double, text: String) { self.time = time; self.text = text }
}

public enum SynchronizedLyrics {
    /// Invalid or out-of-order timing makes the whole source unavailable. Plain lyrics never scroll automatically.
    public static func parse(_ source: String?) -> [TimedLyric] {
        guard let source else { return [] }
        var result: [TimedLyric] = []
        for line in source.components(separatedBy: .newlines) {
            var rest = line[...]
            var times: [Double] = []
            while rest.first == "[", let end = rest.firstIndex(of: "]") {
                let stamp = rest[rest.index(after: rest.startIndex)..<end]
                rest = rest[rest.index(after: end)...]
                let parts = stamp.split(separator: ":", omittingEmptySubsequences: false)
                guard parts.count == 2, let minutes = Double(parts[0]), let seconds = Double(parts[1]) else {
                    if stamp.first?.isNumber == true { return [] }
                    continue
                }
                guard minutes.isFinite, seconds.isFinite, minutes >= 0, seconds >= 0, seconds < 60 else { return [] }
                times.append(minutes * 60 + seconds)
            }
            for time in times { result.append(TimedLyric(time: time, text: rest.trimmingCharacters(in: .whitespaces))) }
        }
        guard !result.isEmpty, zip(result, result.dropFirst()).allSatisfy({ $0.time <= $1.time }) else { return [] }
        return result
    }
    public static func index(at position: Double, in lines: [TimedLyric]) -> Int? {
        var low = 0, high = lines.count
        while low < high {
            let middle = (low + high) / 2
            if lines[middle].time <= position { low = middle + 1 } else { high = middle }
        }
        return low == 0 ? nil : low - 1
    }
}

