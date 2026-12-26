import SwiftUI

extension View {
    /// The frame of a text field in a form. One that takes several lines grows with its text.
    func inputField(focused: Bool = false, multiline: Bool = false) -> some View { modifier(InputField(focused: focused, multiline: multiline)) }
}

private struct InputField: ViewModifier {
    let focused: Bool
    let multiline: Bool
    @Environment(\.theme) private var theme
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
        content.textFieldStyle(.plain).foregroundStyle(theme.text)
            .padding(.horizontal, 10).padding(.vertical, multiline ? 8 : 0).frame(height: multiline ? nil : Theme.Size.row)
            .background(theme.field, in: shape).overlay { shape.strokeBorder(focused ? theme.accentDeep : theme.line).allowsHitTesting(false) }
    }
}
