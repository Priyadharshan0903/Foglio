import SwiftUI

/// A neutral wash under the pointer. This is what tells you a target is live before
/// you commit to clicking — without it a correctly-sized hit area still feels
/// uncertain.
private struct HoverHighlight: ViewModifier {
    let theme: Theme
    var cornerRadius: CGFloat
    /// Suppressed when the element already carries a selected background.
    var active: Bool

    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(hovering && active ? theme.hover : .clear)
            )
            .onHover { hovering = $0 }
    }
}

extension View {
    func hoverHighlight(_ theme: Theme, cornerRadius: CGFloat = Theme.Radius.card, active: Bool = true) -> some View {
        modifier(HoverHighlight(theme: theme, cornerRadius: cornerRadius, active: active))
    }
}
