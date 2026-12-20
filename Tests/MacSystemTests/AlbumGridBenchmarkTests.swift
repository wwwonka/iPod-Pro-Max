#if os(macOS)
import AppKit
import AppLogic
import Foundation
import MacTheme
import Testing
@testable import AppUI

/// Main-thread cost of a dense cover grid, in a window that is never shown. Off by default:
/// `IPPM_BENCH_GRID=1 swift test --filter AlbumGridBenchmark`.
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["IPPM_BENCH_GRID"] != nil))
struct AlbumGridBenchmarkTests {
    private func makeCovers(_ count: Int) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("grid-bench-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let context = try #require(CGContext(data: nil, width: 600, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        for x in 0..<60 {
            context.setFillColor(CGColor(red: CGFloat(x) / 60, green: 0.4, blue: 1 - CGFloat(x) / 60, alpha: 1))
            context.fill(CGRect(x: x * 10, y: (x * 37) % 300, width: 10, height: 300))
        }
        let rep = NSBitmapImageRep(cgImage: try #require(context.makeImage()))
        let data = try #require(rep.representation(using: .jpeg, properties: [:]))
        let first = folder.appendingPathComponent("cover-0.jpg")
        try data.write(to: first)
        for index in 1..<count {
            try FileManager.default.linkItem(at: first, to: folder.appendingPathComponent("cover-\(index).jpg"))
        }
        return folder
    }

    private func report(_ name: String, _ samples: [Double]) {
        let sorted = samples.sorted()
        let at = { (p: Double) in sorted[min(sorted.count - 1, Int(Double(sorted.count) * p))] }
        print(String(format: "GRID %@: median %.2f ms, p95 %.2f ms, max %.2f ms, over 8.3 ms %d/%d",
                     name, at(0.5), at(0.95), sorted.last ?? 0, sorted.filter { $0 > 8.3 }.count, sorted.count))
    }

    /// Runs `step` at about the display's pace and measures the main thread's work in each frame.
    private func frames(_ name: String, _ count: Int, in window: NSWindow, _ step: (Int) -> Void) async throws {
        var samples: [Double] = []
        for index in 0..<count {
            let start = CACurrentMediaTime()
            // The thread's own time, which other processes do not change.
            let spent = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            step(index)
            window.contentView?.layoutSubtreeIfNeeded()
            CATransaction.flush()
            samples.append(Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - spent) / 1e6)
            // Awaiting, not running the loop: decoded covers come back through the main queue.
            try await Task.sleep(nanoseconds: UInt64(max(0.001, 1.0 / 60 - (CACurrentMediaTime() - start)) * 1e9))
        }
        report(name, samples)
    }

    private func missing(in collection: NSCollectionView) -> Int {
        collection.visibleItems().filter {
            $0.view.frame.intersects(collection.visibleRect) && ($0 as? AlbumTile)?.displayedArtwork == nil
        }.count
    }

    @Test func denseGrid() async throws {
        let count = 3000
        let folder = try makeCovers(count)
        defer { try? FileManager.default.removeItem(at: folder) }
        let coordinator = AlbumBrowser.Coordinator()
        coordinator.folder = folder
        coordinator.artworkSize = 96
        coordinator.albums = (0..<count).map {
            AlbumInfo(id: "a\($0)", title: "Album \($0)", year: "", artworkKey: "cover-\($0)", rows: [], durationMs: 0, artist: "Artist \($0)")
        }
        let host = AlbumBrowser.makeHost(coordinator: coordinator)
        host.scroll.scrollerStyle = .overlay
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 1700, height: 1000))
        let window = NSWindow(contentRect: root.frame, styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        window.backgroundColor = .clear // its own drawing is not the grid's
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = root
        host.frame = NSRect(x: 0, y: 0, width: 1700, height: 1000 - CGFloat(titleBarHeight))
        host.autoresizingMask = [.width, .height]
        root.addSubview(host)
        let collection = try #require(host.scroll.documentView as? AlbumCollectionView)
        root.layoutSubtreeIfNeeded()
        coordinator.reflow(collection, reload: true)
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let clip = host.scroll.contentView
        func scroll(_ name: String, _ step: CGFloat) async throws {
            var blank = 0
            try await frames(name, 180, in: window) { _ in
                clip.scroll(to: NSPoint(x: 0, y: clip.bounds.minY + step))
                host.scroll.reflectScrolledClipView(clip)
                blank = max(blank, missing(in: collection))
            }
            print("GRID \(name): at most \(blank) visible covers still to decode, \(coordinator.columns) columns")
        }
        try await scroll("scroll 96 pt", 30)
        try await scroll("scroll back 96 pt", -30)
        coordinator.updateZoom(200, in: collection); coordinator.finishZoom()
        try await Task.sleep(nanoseconds: 800_000_000)
        try await scroll("scroll 200 pt", 30)
        let middle = NSPoint(x: 800, y: collection.visibleRect.midY)
        coordinator.magnify(by: 0, phase: .began, at: middle, in: collection)
        try await frames("pinch 200 to 96 and back", 160, in: window) { index in
            coordinator.magnify(by: index < 80 ? -0.0075 : 0.0075, phase: .changed, at: middle, in: collection)
        }
        coordinator.finishZoom()
        coordinator.updateZoom(96, in: collection); coordinator.finishZoom()
        try await Task.sleep(nanoseconds: 800_000_000)
        // The frosted bar redraws its glass at each width: measured apart.
        for bar in [true, false] {
            host.headerBar?.isHidden = !bar
            try await frames("window 1700 to 1100 and back, \(bar ? "with" : "without") the bar", 160, in: window) { index in
                window.setContentSize(NSSize(width: 1700 - (index < 80 ? index : 160 - index) * 8, height: 1000))
            }
        }
    }
}
#endif
