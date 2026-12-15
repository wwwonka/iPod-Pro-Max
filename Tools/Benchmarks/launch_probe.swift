import AppKit
import CoreGraphics
import Foundation

struct RunSample: Codable {
    var runIndex: Int
    var mode: String
    var pid: Int32
    var exitEarly: Bool
    var exitStatus: Int32?
    var timedOut: Bool
    var firstWindowAnyMs: Double?
    var firstWindowVisibleMs: Double?
    var growStartMs: Double?
    var fullWindowMs: Double?
    var ipodsLogMs: Double?
    var finishedLaunchingMs: Double?
    var finalWidth: Double?
    var finalHeight: Double?
    var stderrTail: [String]
}

struct ProbeReport: Codable {
    var executable: String
    var portableRoot: String
    var mode: String
    var runs: [RunSample]
}

private func parseArgs() -> (exe: String, root: String, noLaunchPanel: Bool, runs: Int, timeoutSec: Double) {
    let args = CommandLine.arguments
    var positional: [String] = []
    var noLaunchPanel = false
    var runs = 3
    var timeoutSec = 15.0
    var i = 1
    while i < args.count {
        switch args[i] {
        case "--no-launch-panel":
            noLaunchPanel = true
        case "--runs":
            i += 1
            if i < args.count, let v = Int(args[i]), v > 0 { runs = v }
        case "--timeout":
            i += 1
            if i < args.count, let v = Double(args[i]), v > 0 { timeoutSec = v }
        default:
            positional.append(args[i])
        }
        i += 1
    }
    guard positional.count >= 2 else {
        fputs("usage: launch_probe <executable> <portable_root> [--no-launch-panel] [--runs N] [--timeout SEC]\n", stderr)
        exit(2)
    }
    return (positional[0], positional[1], noLaunchPanel, runs, timeoutSec)
}

private func windowMetrics(for pid: Int32) -> (anyCount: Int, maxW: Double, maxH: Double, anyVisible: Bool, visibleW: Double, visibleH: Double) {
    guard let list = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] else {
        return (0, 0, 0, false, 0, 0)
    }
    var anyCount = 0
    var maxW = 0.0
    var maxH = 0.0
    var anyVisible = false
    var visibleW = 0.0
    var visibleH = 0.0

    for entry in list {
        guard let ownerPID = entry[kCGWindowOwnerPID as String] as? Int32, ownerPID == pid else { continue }
        let layer = entry[kCGWindowLayer as String] as? Int ?? -1
        guard layer == 0 else { continue }
        guard let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
              let rect = CGRect(dictionaryRepresentation: boundsDict),
              rect.width >= 50, rect.height >= 50 else { continue }

        anyCount += 1
        if Double(rect.width) > maxW { maxW = Double(rect.width) }
        if Double(rect.height) > maxH { maxH = Double(rect.height) }

        let onscreen = (entry[kCGWindowIsOnscreen as String] as? Bool) ?? false
        let alpha = (entry[kCGWindowAlpha as String] as? Double) ?? 1.0
        if onscreen && alpha > 0.01 {
            anyVisible = true
            if Double(rect.width) > visibleW { visibleW = Double(rect.width) }
            if Double(rect.height) > visibleH { visibleH = Double(rect.height) }
        }
    }
    return (anyCount, maxW, maxH, anyVisible, visibleW, visibleH)
}

private func runSingle(exe: String, root: String, noLaunchPanel: Bool, runIndex: Int, timeoutSec: Double) -> RunSample {
    let mode = noLaunchPanel ? "no-launch-panel" : "normal"
    let stderrPipe = Pipe()
    let stdoutPipe = Pipe()
    let lock = NSLock()
    var stderrLines: [String] = []
    var ipodsLogMs: Double?
    var partial = ""

    let process = Process()
    process.executableURL = URL(fileURLWithPath: exe)
    process.arguments = ["--portable-root", root]
    var env = ProcessInfo.processInfo.environment
    env.removeValue(forKey: "IPPM_PORTABLE_ROOT")
    if noLaunchPanel {
        env["IPPM_NO_LAUNCH_PANEL"] = "1"
    } else {
        env.removeValue(forKey: "IPPM_NO_LAUNCH_PANEL")
    }
    env.removeValue(forKey: "IPPM_FRONT")
    env.removeValue(forKey: "IPPM_SNAPSHOT")
    process.environment = env
    process.standardError = stderrPipe
    process.standardOutput = stdoutPipe
    process.standardInput = FileHandle.nullDevice

    var t0: TimeInterval = 0
    stderrPipe.fileHandleForReading.readabilityHandler = { handle in
        let data = handle.availableData
        guard !data.isEmpty, let chunk = String(data: data, encoding: .utf8) else { return }
        let nowMs = (ProcessInfo.processInfo.systemUptime - t0) * 1000.0
        lock.lock()
        partial += chunk
        while let nl = partial.firstIndex(of: "\n") {
            let line = String(partial[..<nl])
            partial = String(partial[partial.index(after: nl)...])
            stderrLines.append(line)
            if ipodsLogMs == nil, line.contains("[app] iPods:") {
                ipodsLogMs = nowMs
            }
        }
        lock.unlock()
    }
    stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
        _ = handle.availableData
    }

    var firstWindowAnyMs: Double?
    var firstWindowVisibleMs: Double?
    var sawLaunchSquare = false
    var growStartMs: Double?
    var fullWindowMs: Double?
    var finishedLaunchingMs: Double?
    var finalWidth: Double?
    var finalHeight: Double?
    var lastW: Double = 0
    var lastH: Double = 0
    var stableTicks = 0
    var exitEarly = false
    var exitStatus: Int32?
    var timedOut = false

    t0 = ProcessInfo.processInfo.systemUptime
    do {
        try process.run()
    } catch {
        stderrPipe.fileHandleForReading.readabilityHandler = nil
        stdoutPipe.fileHandleForReading.readabilityHandler = nil
        return RunSample(
            runIndex: runIndex, mode: mode, pid: -1, exitEarly: true, exitStatus: -1,
            timedOut: false, firstWindowAnyMs: nil, firstWindowVisibleMs: nil,
            growStartMs: nil, fullWindowMs: nil, ipodsLogMs: nil,
            finishedLaunchingMs: nil, finalWidth: nil, finalHeight: nil,
            stderrTail: ["Failed to launch: \(error.localizedDescription)"]
        )
    }

    let pid = process.processIdentifier
    defer {
        if process.isRunning {
            process.terminate()
            let stopDeadline = ProcessInfo.processInfo.systemUptime + 3.0
            while process.isRunning && ProcessInfo.processInfo.systemUptime < stopDeadline {
                usleep(20_000)
            }
            if process.isRunning {
                kill(pid, SIGKILL)
                process.waitUntilExit()
            }
        }
        stderrPipe.fileHandleForReading.readabilityHandler = nil
        stdoutPipe.fileHandleForReading.readabilityHandler = nil
    }

    let deadline = t0 + timeoutSec
    while ProcessInfo.processInfo.systemUptime < deadline {
        let nowMs = (ProcessInfo.processInfo.systemUptime - t0) * 1000.0
        if !process.isRunning {
            exitEarly = true
            exitStatus = process.terminationStatus
            break
        }

        let metrics = windowMetrics(for: pid)
        if firstWindowAnyMs == nil && metrics.anyCount > 0 {
            firstWindowAnyMs = nowMs
        }
        if !noLaunchPanel && !sawLaunchSquare && metrics.anyCount > 0 && metrics.maxW <= 300 {
            sawLaunchSquare = true
        }
        if firstWindowVisibleMs == nil && metrics.anyVisible {
            firstWindowVisibleMs = nowMs
        }
        if !noLaunchPanel && sawLaunchSquare && growStartMs == nil && metrics.anyVisible && metrics.visibleW > 300 {
            growStartMs = nowMs
        }
        if fullWindowMs == nil && metrics.anyVisible && metrics.visibleW >= 1000 && metrics.visibleH >= 600 {
            if metrics.visibleW == lastW && metrics.visibleH == lastH {
                stableTicks += 1
            } else {
                lastW = metrics.visibleW
                lastH = metrics.visibleH
                stableTicks = 0
            }
            if stableTicks >= 5 || noLaunchPanel {
                fullWindowMs = nowMs
                finalWidth = metrics.visibleW
                finalHeight = metrics.visibleH
            }
        }
        if finishedLaunchingMs == nil,
           let running = NSRunningApplication(processIdentifier: pid),
           running.isFinishedLaunching {
            finishedLaunchingMs = nowMs
        }

        lock.lock()
        let gotIpods = ipodsLogMs != nil
        lock.unlock()

        if fullWindowMs != nil && gotIpods {
            // Brief settle to flush any pending stderr lines.
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
            break
        }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.004))
    }

    lock.lock()
    let gotIpodsFinal = ipodsLogMs
    if !partial.isEmpty { stderrLines.append(partial); partial = "" }
    let tail = Array(stderrLines.suffix(12))
    lock.unlock()

    if !exitEarly && (fullWindowMs == nil || gotIpodsFinal == nil) {
        timedOut = true
    }

    return RunSample(
        runIndex: runIndex,
        mode: mode,
        pid: pid,
        exitEarly: exitEarly,
        exitStatus: exitStatus,
        timedOut: timedOut,
        firstWindowAnyMs: firstWindowAnyMs,
        firstWindowVisibleMs: firstWindowVisibleMs,
        growStartMs: growStartMs,
        fullWindowMs: fullWindowMs,
        ipodsLogMs: gotIpodsFinal,
        finishedLaunchingMs: finishedLaunchingMs,
        finalWidth: finalWidth,
        finalHeight: finalHeight,
        stderrTail: tail
    )
}

let cfg = parseArgs()
var samples: [RunSample] = []
for idx in 1...cfg.runs {
    let sample = runSingle(
        exe: cfg.exe,
        root: cfg.root,
        noLaunchPanel: cfg.noLaunchPanel,
        runIndex: idx,
        timeoutSec: cfg.timeoutSec
    )
    samples.append(sample)
    usleep(250_000)
}

let report = ProbeReport(
    executable: cfg.exe,
    portableRoot: cfg.root,
    mode: cfg.noLaunchPanel ? "no-launch-panel" : "normal",
    runs: samples
)
let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
let json = try encoder.encode(report)
if let text = String(data: json, encoding: .utf8) {
    print(text)
}
