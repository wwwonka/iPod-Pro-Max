import DefaultBackend
import DeviceKit
import Foundation
import iPodKit
import MediaKit
import SwiftCrossUI
#if os(Windows)
    import WinSDK
#endif

/// Optional diagnostic output; the default Windows log also stays on the portable volume.
private let logFile: String? = {
    if let path = ProcessInfo.processInfo.environment["IPPM_LOG"] { return path }
    #if os(Windows)
        return PortableRoot.url?.appendingPathComponent("iPod Pro Max/Persistent Data/Logs/app.log").path
    #else
        return nil
    #endif
}()
let logQueue = DispatchQueue(label: "ipodpromax.log", qos: .utility)

/// stderr is unbuffered, so timings show up even when stdout is piped. `IPPM_LOG=<file>` also
/// appends to a file, for apps started from a desktop shell (no console to read).
func flushLog() { logQueue.sync {} }

func audioTrace(_ message: String) {
    guard ProcessInfo.processInfo.environment["IPPM_CHECK_AUDIO"] != nil else { return }
    log("[audio check] " + message); flushLog()
}

func log(_ message: String) {
    if let path = logFile {
        logQueue.async {
            let url = URL(fileURLWithPath: path)
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber, size.intValue > 1_000_000 {
                try? FileManager.default.removeItem(at: url)
            }
            if let file = fopen(path, "a") { fputs(message + "\n", file); fclose(file) }
        }
    }
    // A Windows app started from Explorer has no console: writing to the missing handle traps in
    // Foundation (the launch crash) or stalls in the C runtime, so only write when there is one.
    #if os(Windows)
        guard GetFileType(GetStdHandle(STD_ERROR_HANDLE)) != DWORD(FILE_TYPE_UNKNOWN) else { return }
    #endif
    fputs(message + "\n", stderr)
}
