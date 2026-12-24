import SwiftUI

/// The two button weights used across pages. One primary action per view.
/// These are the system's glass buttons where macOS has them.
struct ActionButtonStyle: PrimitiveButtonStyle {
    var primary = false
    @Environment(\.theme) private var theme
    @Environment(\.controlActiveState) private var activity

    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        // The system drops the tint in inactive windows, so the label follows.
        let faded = Glass.available && activity == .inactive
        let button = Button(role: configuration.role, action: configuration.trigger) {
            configuration.label.font(Typo.sans(12, primary ? .semibold : .medium)).lineLimit(1)
                .foregroundStyle(primary && !faded ? theme.onAccent : theme.text)
        }
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            if primary { button.buttonStyle(.glassProminent).tint(theme.accent) } else { button.buttonStyle(.glass) }
        } else {
            button.buttonStyle(SolidActionStyle(primary: primary))
        }
        #else
        button.buttonStyle(SolidActionStyle(primary: primary))
        #endif
    }
}

private struct SolidActionStyle: ButtonStyle {
    let primary: Bool
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        configuration.label.padding(.horizontal, 11).frame(height: 28)
            .background(primary ? theme.accent : hovering ? theme.hover : .clear, in: shape)
            .overlay { if primary { shape.fill(Color.black.opacity(hovering ? 0.08 : 0)) } else { shape.strokeBorder(theme.line) } }
            .contentShape(shape).opacity(!enabled ? 0.45 : configuration.isPressed ? 0.7 : 1)
            .onHover { hovering = $0 }
    }
}

extension PrimitiveButtonStyle where Self == ActionButtonStyle {
    static var primaryAction: ActionButtonStyle { ActionButtonStyle(primary: true) }
    static var secondaryAction: ActionButtonStyle { ActionButtonStyle() }
}
