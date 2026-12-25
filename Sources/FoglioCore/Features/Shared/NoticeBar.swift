import SwiftUI

/// One line about a problem, with the way to solve it if there is one.
struct NoticeBar<Action: View>: View {
    let message: String
    @ViewBuilder let action: Action
    @Environment(\.theme) private var theme
    init(_ message: String, @ViewBuilder action: () -> Action) { self.message = message; self.action = action() }
    var body: some View {
        HStack(spacing: 9) {
            GlyphIcon(.triangleAlert).foregroundStyle(theme.attention)
            Text(message).font(Theme.font(.label)).foregroundStyle(theme.text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            action.buttonStyle(.secondaryAction).fixedSize()
        }
        .padding(.leading, 12).padding(.trailing, 5).padding(.vertical, 5).frame(minHeight: Theme.Size.control + 10)
        .background(theme.attention.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.Radius.control))
        .accessibilityElement(children: .contain)
    }
}

extension NoticeBar where Action == EmptyView {
    init(_ message: String) { self.init(message) { EmptyView() } }
}
