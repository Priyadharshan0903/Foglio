import SwiftUI

extension View {
    /// The frame of a text field in a form.
    func inputField(focused: Bool = false) -> some View { modifier(InputField(focused: focused)) }
}

private struct InputField: ViewModifier {
    let focused: Bool
    @Environment(\.theme) private var theme
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
        content.textFieldStyle(.plain).foregroundStyle(theme.text)
            .padding(.horizontal, 10).frame(height: Theme.Size.row)
            .background(theme.field, in: shape).overlay { shape.strokeBorder(focused ? theme.accentDeep : theme.line).allowsHitTesting(false) }
    }
}
