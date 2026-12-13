import DefaultBackend
import DeviceKit
import Foundation
import iPodKit
import MediaKit
import SwiftCrossUI

/// The toolbar row at the top of the detail column, in the transparent title bar on macOS.
struct DetailHeader<Controls: View>: View {
    var title: String
    var subtitle: String
    var controls: Controls

    init(title: String, subtitle: String, @ViewBuilder controls: () -> Controls) {
        self.title = title
        self.subtitle = subtitle
        self.controls = controls()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                // Room for the traffic lights and the toggle where the sidebar no longer covers
                // them: the title follows the sidebar's edge as it slides.
                TitleClearance()
                HStack(spacing: 12) {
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
        controls = EmptyView()
    }
}

func songCount(_ n: Int) -> String {
    n == 1 ? "1 song" : "\(n) songs"
}

func videoCount(_ n: Int) -> String {
    n == 1 ? "1 video" : "\(n) videos"
}
