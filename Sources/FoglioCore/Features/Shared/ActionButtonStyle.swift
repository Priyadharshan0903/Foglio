import SwiftUI

/// The two button weights used across pages. One primary action per view.
struct ActionButtonStyle: ButtonStyle {
    var primary = false
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        configuration.label
            .font(Typo.sans(12, primary ? .semibold : .medium)).lineLimit(1)
            .foregroundStyle(primary ? theme.onAccent : theme.text)
            .padding(.horizontal, 11).frame(height: 28)
            .background(primary ? theme.accent : hovering ? theme.hover : .clear, in: shape)
            .overlay { if primary { shape.fill(Color.black.opacity(hovering ? 0.08 : 0)) } else { shape.strokeBorder(theme.line) } }
            .contentShape(shape).opacity(!enabled ? 0.45 : configuration.isPressed ? 0.7 : 1)
            .onHover { hovering = $0 }
    }
}

extension ButtonStyle where Self == ActionButtonStyle {
    static var primaryAction: ActionButtonStyle { ActionButtonStyle(primary: true) }
    static var secondaryAction: ActionButtonStyle { ActionButtonStyle() }
}
