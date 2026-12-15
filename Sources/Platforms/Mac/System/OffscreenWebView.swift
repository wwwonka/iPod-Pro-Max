#if canImport(WebKit) && canImport(AppKitBackend)
import AppKit
import WebKit

/// Keeps an on-demand WebKit view active outside the visible desktop.
@MainActor
final class OffscreenWebView {
    private let window: NSWindow
    private let webView: WKWebView

    init(webView: WKWebView) {
        self.webView = webView
        window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: webView.frame.size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.contentView = webView
        window.orderBack(nil)
    }

    func close(scriptHandlerName: String? = nil) {
        webView.stopLoading()
        if let scriptHandlerName {
            webView.configuration.userContentController.removeScriptMessageHandler(forName: scriptHandlerName)
        }
        webView.navigationDelegate = nil
        window.close()
    }
}
#endif
