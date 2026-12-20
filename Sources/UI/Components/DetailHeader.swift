import Foundation
import SwiftCrossUI

/// The toolbar row at the top of the detail column, in the transparent title bar on macOS.
struct DetailHeader<Controls: View>: View {
    var title: String
    var subtitle: String
    var onBack: (() -> Void)?
    var controls: Controls

    init(title: String, subtitle: String, onBack: (() -> Void)? = nil, @ViewBuilder controls: () -> Controls) {
        self.title = title
        self.subtitle = subtitle
        self.onBack = onBack
        self.controls = controls()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                // Room for the traffic lights and the toggle where the sidebar no longer covers
                // them: the title follows the sidebar's edge as it slides.
                TitleClearance()
                HStack(spacing: 12) {
                    #if canImport(AppKitBackend)
                    if let onBack {
                        PageNavigationBackButtonMac(onBack: onBack)
                    }
                    #endif
                    #if !canImport(AppKitBackend)
                    VStack(alignment: .leading, spacing: 1) {
                        // One line each, truncated when the window is narrow, as in a Mac toolbar.
                        Text(title).font(.system(size: subtitle.isEmpty ? 15 : 13, weight: .bold)).lineLimit(1)
                        if !subtitle.isEmpty {
                            Text(subtitle).font(.system(size: 11)).foregroundColor(.gray).lineLimit(1)
                        }
                    }
                    #endif
                    Spacer()
                    controls
                }
            }
            .padding(.horizontal, 10)
            .frame(height: titleBarHeight)
            #if !canImport(AppKitBackend)
            Divider()
            #endif
        }
    }
}

extension DetailHeader where Controls == EmptyView {
    init(title: String, subtitle: String) {
        self.title = title
        self.subtitle = subtitle
        onBack = nil
        controls = EmptyView()
    }
}
