import SwiftUI

/// Switches between a few choices that are all in view. The fill slides to the
/// selected one. The whole control is one Tab stop, moved with the arrow keys.
struct SegmentedControl<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(value: Value, label: String)]
    /// Shares the available width instead of fitting the labels.
    var fills = false
    @Environment(\.theme) private var theme
    @FocusState private var focused: Bool
    @Namespace private var namespace

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in segment(option.label, active: option.value == selection) { selection = option.value } }
        }
        .padding(2).frame(height: Theme.Size.control)
        .background(theme.track, in: shape).overlay { shape.strokeBorder(focused ? theme.accentDeep : theme.line).allowsHitTesting(false) }
        .motion(value: selection)
        .focusable(interactions: .activate).focused($focused).focusEffectDisabled()
        .onMoveCommand { direction in
            guard let index = options.firstIndex(where: { $0.value == selection }) else { return }
            let next = direction == .left ? index - 1 : direction == .right ? index + 1 : index
            if options.indices.contains(next) { selection = options[next].value }
        }
        .accessibilityRepresentation {
            Picker(title, selection: $selection) { ForEach(options, id: \.value) { Text($0.label).tag($0.value) } }
        }
    }

    private func segment(_ label: String, active: Bool, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: max(0, Theme.Radius.control - 2), style: .continuous)
        return Button(action: action) {
            Text(label).font(Theme.font(.label, .medium)).foregroundStyle(active ? theme.text : theme.muted).fixedSize()
                .padding(.horizontal, 11).frame(maxWidth: fills ? .infinity : nil, maxHeight: .infinity)
                .background {
                    if active {
                        Color.clear.glassControl(theme.raised, line: theme.line, in: shape).matchedGeometryEffect(id: "selection", in: namespace)
                    }
                }
        }.buttonStyle(.flat).focusable(false)
    }
}
