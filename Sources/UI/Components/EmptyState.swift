import AppLogic
import SwiftCrossUI

/// Draws an `EmptyStateContent`: the symbol above a title and one sentence, centred in the page.
struct EmptyState: View {
    var icon: String
    var title: String
    var message: String

    init(icon: String, title: String, message: String) {
        self.icon = icon
        self.title = title
        self.message = message
    }

    init(_ content: EmptyStateContent) {
        self.init(icon: content.icon, title: content.title, message: content.message)
    }

    var body: some View {
        VStack(spacing: 10) {
            Spacer()
            Symbol(name: icon, size: 56, pointSize: 44, tint: .secondary)
            Text(title).font(.system(size: 17, weight: .bold))
            Text(message)
                .foregroundColor(.gray)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 400)
                .padding(.bottom, 66)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}
