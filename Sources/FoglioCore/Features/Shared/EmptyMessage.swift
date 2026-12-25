import SwiftUI

/// Says why a page has nothing to show, and what to do about it.
struct EmptyMessage<Action: View>: View {
    let title: String
    let message: String
    @ViewBuilder let action: Action
    @Environment(\.theme) private var theme

    init(_ title: String, _ message: String, @ViewBuilder action: () -> Action) {
        self.title = title; self.message = message; self.action = action()
    }

    var body: some View {
        VStack(spacing: 6) {
            Text(title).font(Theme.font(.heading, .semibold)).foregroundStyle(theme.text)
            Text(message).font(Theme.font(.body)).foregroundStyle(theme.muted)
            action.padding(.top, 10)
        }.multilineTextAlignment(.center).frame(maxWidth: .infinity)
    }
}

extension EmptyMessage where Action == EmptyView {
    init(_ title: String, _ message: String) { self.init(title, message) { EmptyView() } }
}
