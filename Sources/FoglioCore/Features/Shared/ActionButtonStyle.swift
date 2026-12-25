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
        let pressed = configuration.isPressed
        configuration.label.font(Theme.font(.label, primary ? .semibold : .medium)).lineLimit(1)
            .foregroundStyle(primary ? theme.onAccent : theme.text)
            .padding(.horizontal, 12).frame(height: Theme.Size.control)
            .background(feedback(pressed: pressed), in: shape)
            .glassControl(primary ? theme.accent : theme.raised, line: primary ? .clear : theme.line, film: primary ? .accent : .control, in: shape)
            .modifier(SolidEdge(shape: shape, highlight: primary ? 0.24 : theme.isDark ? 0.07 : 0, lifted: enabled && !pressed))
            .contentShape(shape).opacity(enabled ? 1 : 0.45)
            .onHover { hovering = $0 }
            .motion(Motion.fade, value: hovering)
            .motion(Motion.fade, value: pressed)
    }

    /// A primary button moves away from the color of its label, so the label
    /// gets easier to read under the pointer, not harder.
    private func feedback(pressed: Bool) -> Color {
        guard enabled, hovering || pressed else { return .clear }
        guard primary else { return pressed ? theme.selected : theme.hover }
        let lightLabel = Shade.contrast(Shade.hex(theme.onAccent), 0) > 4.5
        return (lightLabel ? Color.black : .white).opacity(pressed ? 0.2 : 0.1)
    }
}

/// The lit top edge and small shadow that glass draws by itself.
private struct SolidEdge<S: InsettableShape>: ViewModifier {
    let shape: S
    let highlight: Double
    let lifted: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if Glass.available {
            content
        } else {
            content
                .overlay {
                    shape.strokeBorder(LinearGradient(colors: [.white.opacity(highlight), .clear], startPoint: .top, endPoint: .center))
                        .allowsHitTesting(false)
                }
                .shadow(color: .black.opacity(lifted && Appearance.current.shadows ? 0.08 : 0), radius: 1, y: 1)
        }
    }
}

extension ButtonStyle where Self == ActionButtonStyle {
    static var primaryAction: ActionButtonStyle { ActionButtonStyle(primary: true) }
    static var secondaryAction: ActionButtonStyle { ActionButtonStyle() }
}
