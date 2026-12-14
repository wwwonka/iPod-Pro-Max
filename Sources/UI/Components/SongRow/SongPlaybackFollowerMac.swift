#if canImport(AppKitBackend)
import AppKit
import AppLogic

/// Keeps what is playing marked in a list of songs, and moves its bars only while they are on screen.
@MainActor final class SongPlaybackFollower {
    /// The song of a row, and the start of its cell when it is on screen.
    typealias Lead = (song: TrackRow, lead: SongLead)

    private weak var table: NSTableView?
    private let lead: (Int) -> Lead?
    private var observations: [ChangeObservation] = []
    private var link: LCDSpectrumDisplayLink?
    private var visibility: NSObjectProtocol?

    init(_ table: NSTableView, lead: @escaping (Int) -> Lead?) {
        self.table = table
        self.lead = lead
        observations = [AppModel.shared.playback.didChange.observe { [weak self] in self?.refresh() },
                        AppModel.shared.player.didChange.observe { [weak self] in self?.refreshBars() }]
    }
    deinit {
        link?.stop()
        if let visibility { NotificationCenter.default.removeObserver(visibility) }
    }

    /// To call when the table enters or leaves a window.
    func windowChanged() {
        if let visibility { NotificationCenter.default.removeObserver(visibility) }
        visibility = table?.window.map { window in
            NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshBars() }
            }
        }
        refresh()
    }

    /// To call for each cell as it is filled.
    func show(_ song: TrackRow, in lead: SongLead) {
        let playback = AppModel.shared.playback
        lead.isUnavailable = song.path == nil
        lead.isCurrent = playback.isCurrent(song)
        lead.isPlaying = lead.isCurrent && playback.playing
    }

    func refresh() {
        table?.enumerateAvailableRowViews { _, row in
            if let (song, lead) = self.lead(row) { self.show(song, in: lead) }
        }
        refreshBars()
    }

    /// Also to call when the list scrolls or the pointer moves to another row.
    func refreshBars() {
        guard AppModel.shared.playback.playing, table?.window?.occlusionState.contains(.visible) == true,
              !movingLeads().isEmpty else { link?.stop(); return }
        if link == nil { link = LCDSpectrumDisplayLink { [weak self] in self?.moveBars() } }
        link?.start(reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        moveBars()
    }

    private func moveBars() {
        let leads = AppModel.shared.playback.playing ? movingLeads() : []
        guard !leads.isEmpty else { link?.stop(); return }
        let levels = songAudioBarLevels(at: AppModel.shared.playback.exactPosition)
        for lead in leads { lead.bars.levels = levels }
    }

    private func movingLeads() -> [SongLead] {
        guard let table, !table.isHiddenOrHasHiddenAncestor else { return [] }
        let visible = table.rows(in: table.visibleRect)
        guard visible.length > 0 else { return [] }
        return (visible.location..<NSMaxRange(visible)).compactMap { row in
            lead(row).flatMap { $0.lead.bars.isHidden ? nil : $0.lead }
        }
    }
}
#endif
