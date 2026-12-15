#if APP_CHECKS
import AppLogic
import Foundation
#if canImport(AppKitBackend)
import AppKit
#endif
import SwiftCrossUI

extension ContentView {
    /// `IPPM_BENCH=1`: switches sections like sidebar clicks and logs how long each update takes
    /// until the main thread is free again, then quits.
    func benchSidebar() async {
        let rounds = Int(ProcessInfo.processInfo.environment["IPPM_BENCH"] ?? "") ?? 1
        let steps: [SidebarItem] = Array(repeating: [.podcasts, .music, .videos, .music, .audiobooks, .music, .photos, .music], count: rounds).flatMap { $0 }
        for item in steps {
            let start = Date()
            navigation.show(item)
            let idle = await mainThreadIdle()
            log("[bench] \(item.title): \(Int(idle.timeIntervalSince(start) * 1000)) ms")
        }
        navigation.show(.artists)
        for artist in library?.artists.prefix(8) ?? [] {
            let start = Date()
            navigation.selectedGroups = [artist.id]
            let idle = await mainThreadIdle()
            log("[bench] artist \(artist.id): \(Int(idle.timeIntervalSince(start) * 1000)) ms")
        }
        if let ids = library?.artists.prefix(3).map(\.id), !ids.isEmpty {
            let start = Date()
            navigation.selectedGroups = Set(ids)
            let idle = await mainThreadIdle()
            log("[bench] 3 artists: \(Int(idle.timeIntervalSince(start) * 1000)) ms")
        }
        for playlist in library?.playlists.prefix(3) ?? [] {
            let start = Date()
            navigation.show(.playlist(playlist.id))
            let idle = await mainThreadIdle()
            log("[bench] playlist \(playlist.name): \(Int(idle.timeIntervalSince(start) * 1000)) ms")
        }
        if ProcessInfo.processInfo.environment["IPPM_BENCH_DEVICE_SIDEBAR"] != nil,
           let device = devices.all.first {
            navigation.show(.device(device.id))
        } else {
            navigation.show(.music)
        }
        _ = await mainThreadIdle()
        // The chrome logs how many frames each slide drew ([bench] sidebar ...).
        for _ in 0..<4 {
            toggleSidebar()
            try? await Task.sleep(nanoseconds: UInt64((SidebarSlide.duration + 0.55) * 1e9))
        }
        exit(0)
    }

    /// Populated-view benchmark against the launching simulated iPod, without scanning music,
    /// fetching artwork or transferring media. Includes repeat-visit cache evidence.
    func benchLoadedViews() async {
        guard let library, let loaded = portableLibrary else { log("FAIL: views benchmark needs a portable root"); exit(1) }
        if !devices.all.isEmpty { await devices.cache.prefetch(devices.all) }
        let reads = devices.cache.readCount
        let photoStart = Date()
        _ = await PhotoInventory.shared.load(loaded.store)
        log("[bench] photos inventory first load: \(Int(Date().timeIntervalSince(photoStart) * 1000)) ms")
        let scans = PhotoInventory.shared.scanCount
        var steps: [SidebarItem] = [.music, .recentMusic, .artists, .albums, .music, .albums, .artists, .favorites, .soundtracks, .classical,
                                    .allPlaylists, .podcasts, .audiobooks, .photos, .videos]
        steps += library.playlists.prefix(3).map { .playlist($0.id) }
        steps += devices.all.map { .device($0.id) }
        for round in 1...6 {
            for item in steps {
                let start = processorTime()
                navigation.show(item)
                // SwiftCrossUI updates views a little later and merges updates that come too fast: without
                // this pause the next page replaces this one before it is ever drawn.
                try? await Task.sleep(nanoseconds: 350_000_000)
                drawVisibleWindows()
                log("[bench] views round \(round) \(item.title): \(String(format: "%.1f", (processorTime() - start) * 1000)) ms")
            }
        }
        log("[bench] repeat navigation: additional device reads \(devices.cache.readCount - reads), photo scans \(PhotoInventory.shared.scanCount - scans)")
        log("[bench] populated library: \(library.allRows.count) songs, \(model.podcasts.shows.count) podcast shows, \(model.sources.audiobookRows.count) audiobook chapters")
        await benchSidebar()
    }

    /// Seconds of processor the app has used, on every core: what a page costs, pauses left out.
    private func processorTime() -> Double { Double(clock()) / Double(CLOCKS_PER_SEC) }

    /// The time to a page the user can see, not only to a view that is laid out.
    private func drawVisibleWindows() {
        #if canImport(AppKitBackend)
        for window in NSApplication.shared.windows where window.isVisible { window.displayIfNeeded() }
        CATransaction.flush()
        #endif
    }

    var deviceBenchmarkReady: Bool {
        ProcessInfo.processInfo.environment["IPPM_BENCH_DEVICES"] != nil && library != nil && !model.sources.scanning && devices.all.count >= 2
    }

    /// Development-only benchmark: real native page layout, after connection data is ready.
    func benchDevicePages() async {
        let targets = devices.all
        await devices.cache.prefetch(targets)
        let reads = devices.cache.readCount
        var times: [Double] = []
        for _ in 0..<10 {
            for device in targets {
                let start = Date()
                navigation.show(.device(device.id))
                let idle = await mainThreadIdle()
                times.append(idle.timeIntervalSince(start) * 1000)
            }
        }
        let sorted = times.sorted()
        log("[bench] device pages: \(times.count) switches, median \(sorted[sorted.count / 2]) ms, max \(sorted.last ?? 0) ms; additional reads \(devices.cache.readCount - reads)")
        exit(0)
    }
}
#endif
