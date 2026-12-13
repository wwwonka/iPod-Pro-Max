import Foundation
import iPodKit
import MediaKit
import SwiftCrossUI
#if canImport(AppKit)
    import AppKit
#endif

var fileManagerName: String {
    #if os(macOS)
        "Finder"
    #elseif os(Windows)
        "Explorer"
    #else
        "Files"
    #endif
}

/// Opens the iPod in the system's file manager.
func showInFileManager(_ url: URL) {
    #if os(macOS)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    #else
        let process = Process()
        #if os(Windows)
            process.executableURL = URL(fileURLWithPath: "C:\\Windows\\explorer.exe")
            process.arguments = [FileOps.nativePath(url)]
        #else
            process.executableURL = URL(fileURLWithPath: "/usr/bin/xdg-open")
            process.arguments = [url.path]
        #endif
        try? process.run()
    #endif
}
