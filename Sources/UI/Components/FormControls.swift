import Foundation
import iPodKit
import MediaKit
import SwiftCrossUI

/// SwiftUI's GroupBox on macOS: an optional title above a rounded, lightly filled box.
struct GroupBox<Content: View>: View {
    var title: String?
    var content: Content

    init(title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title { Text(title).font(.system(size: 13, weight: .bold)).padding(.leading, 2) }
            content
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    ZStack {
                        RoundedRectangle(cornerRadius: 6).fill(MacColor.groupFill)
                        RoundedRectangle(cornerRadius: 6).stroke(MacColor.groupBorder)
                    }
                )
        }
    }
}

struct Caption: View {
    var text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.system(size: 10)).foregroundColor(MacColor.secondaryText)
    }
}

/// A Mac checkbox: the box, then its title (SwiftCrossUI's Toggle puts the title first, so its
/// own title stays empty).
struct CheckboxRow: View {
    var title: String
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 2) {
            Toggle("", isOn: $isOn).toggleStyle(.checkbox)
            Text(title).onTapGesture { isOn.toggle() }
        }
    }
}

/// Radio buttons: native on macOS and Windows; drawn on GTK, whose backend has none.
struct RadioGroup<Value: Equatable & CustomStringConvertible>: View {
    var options: [Value]
    @Binding var selection: Value?

    var body: some View {
        #if canImport(GtkBackend)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(0..<options.count), id: \.self) { (i: Int) in
                    HStack(spacing: 6) {
                        ZStack {
                            Circle().stroke(MacColor.secondaryText).frame(width: 14, height: 14)
                            if selection == options[i] { Circle().fill(MacColor.accent).frame(width: 8, height: 8) }
                        }
                        Text(options[i].description)
                    }
                    .onTapGesture { selection = options[i] }
                }
            }
        #else
            Picker(of: options, selection: $selection).pickerStyle(.radioGroup)
        #endif
    }
}

/// A bordered button with a symbol before its title, like SwiftUI's `Label` in a Button.
struct LabelButton: View {
    var title: String
    var icon: String
    var action: @MainActor @Sendable () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Symbol(name: icon, size: 14, pointSize: 12, tint: .primary)
                Text(title)
            }
        }
    }
}

/// `.borderedProminent` at `.large` size: accent fill, white title and symbol.
struct ProminentButton: View {
    var title: String
    var icon: String
    var enabled = true
    var action: @MainActor @Sendable () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Symbol(name: icon, size: 16, pointSize: 13, tint: .color(MacColor.whiteTint))
            Text(title).font(.system(size: 13)).foregroundColor(.white)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .frame(minWidth: 80)
        .background(RoundedRectangle(cornerRadius: 7).fill(enabled ? MacColor.accent : MacColor.accent.opacity(0.45)))
        .onTapGesture { if enabled { action() } }
    }
}

extension View {
    /// The legend's items keep their width instead of truncating, as in the app. Not on WinUI:
    /// there `fixedSize` inside the page overflows the stack (layout recursion) when it appears.
    @ViewBuilder
    func legendFixedSize() -> some View {
        #if os(Windows)
            self
        #else
            fixedSize()
        #endif
    }
}
