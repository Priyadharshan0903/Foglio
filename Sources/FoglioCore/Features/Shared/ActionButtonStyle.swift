import SwiftUI

/// The two button weights used across pages. One primary action per view.
///
/// Drawn from the palette over glass rather than with the system's glass
/// button styles. Those take on the surrounding accent in active windows and
/// turn grey in inactive ones, which left labels unreadable.
struct ActionButtonStyle: ButtonStyle {
    var primary = false
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
        configuration.label.font(Theme.font(.label, primary ? .semibold : .medium)).lineLimit(1)
            .foregroundStyle(primary ? theme.onAccent : theme.text)
            .padding(.horizontal, 11).frame(height: Theme.Size.control)
            .background {
                shape.fill(primary ? theme.accent : theme.raised)
                shape.fill(primary ? Color.black.opacity(hovering ? 0.08 : 0) : hovering ? theme.hover : .clear)
                shape.strokeBorder(primary ? .clear : theme.line)
            }
            .controlGlass(in: shape)
            .contentShape(shape).opacity(!enabled ? 0.45 : configuration.isPressed ? 0.75 : 1)
            .onHover { hovering = $0 }
            .motion(Motion.fade, value: hovering)
    }
}

private extension View {
    /// Adds the system's edge light and press response around a filled control.
    @ViewBuilder func controlGlass(in shape: RoundedRectangle) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) { glassEffect(.regular.interactive(), in: shape) } else { self }
        #else
        self
        #endif
    }
}

extension ButtonStyle where Self == ActionButtonStyle {
    static var primaryAction: ActionButtonStyle { ActionButtonStyle(primary: true) }
    static var secondaryAction: ActionButtonStyle { ActionButtonStyle() }
}
