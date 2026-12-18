import Foundation
import SubscriptionKit

/// What a download button shows, for one song or a whole playlist. Local songs have no phase.
public enum DownloadPhase: Equatable, Sendable {
    /// Not here: ↓.
    case offered
    /// All songs in a subscription are here.
    case downloaded
    /// Couldn't be downloaded, and why.
    case failed(String)
    /// Its turn hasn't come.
    case waiting
    /// Found or reached, but nothing has arrived yet.
    case connecting
    /// From 0 to 1.
    case downloading(Double)

    /// A click stops it; otherwise a click starts it.
    public var isUnderWay: Bool {
        switch self {
        case .downloaded, .offered, .failed: false
        case .waiting, .connecting, .downloading: true
        }
    }

    /// In a song's row, ↓ only shows under the pointer. The rest stays in view.
    public var needsPointer: Bool { self == .offered }

    /// The button's tooltip.
    public var help: String {
        switch self {
        case .offered: "Download"
        case .downloaded: "Downloaded"
        case .failed(let reason): "\(reason.hasSuffix(".") ? String(reason.dropLast()) : reason) — click to try again"
        case .waiting: "Waiting to download — click to stop"
        case .connecting: "Connecting — click to stop"
        case .downloading(let done): "\(Int((done * 100).rounded()))% downloaded — click to stop"
        }
    }

    init?(_ state: SubscribedTrackState) {
        switch state {
        case .available: return nil
        case .notDownloaded: self = .offered
        case .waiting: self = .waiting
        case .searching: self = .connecting
        case .downloading(_, let done): self = done > 0 ? .downloading(min(1, done)) : .connecting
        case .notFound: self = .failed("Not found in any download source")
        case .failed(let reason): self = .failed(reason)
        case .noDownloadSource: self = .failed("Enable a download source in Settings › Advanced")
        }
    }

    /// Several songs together. An empty collection has no download status.
    init?(songs: some Sequence<SubscribedTrackState>, finished: Int, total: Int) {
        var hasSongs = false, missing = false, underWay = false, started = false, arrived = 0.0
        for state in songs {
            hasSongs = true
            guard let phase = DownloadPhase(state) else { continue }
            missing = true
            if phase.isUnderWay { underWay = true }
            if phase == .connecting { started = true }
            if case .downloading(let done) = phase { started = true; arrived += done }
        }
        if underWay, total > 0 {
            let done = (Double(finished) + arrived) / Double(total)
            self = done > 0 ? .downloading(min(1, done)) : started ? .connecting : .waiting
        } else if missing {
            self = .offered
        } else if hasSongs {
            self = .downloaded
        } else {
            return nil
        }
    }
}
