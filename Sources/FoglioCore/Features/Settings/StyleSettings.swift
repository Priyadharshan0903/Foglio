import SwiftUI

/// Colors on top of the theme, and the shape, spacing and effects of the app.
struct StyleSettings: View {
    @Bindable var state: AppState
    private var theme: Theme { state.theme }
    private var look: Appearance { state.appearance }

    var body: some View {
        SettingsCard("Colors", hint: "Changes apply to the \(state.themeMode.label) theme. Each theme keeps its own.", theme: theme) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: Theme.scaled(230)), spacing: 28)], spacing: 10) {
                ForEach(ColorRole.allCases) { colorRow($0) }
            }
            if let warning = theme.contrastWarning {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    GlyphIcon(.triangleAlert).foregroundStyle(theme.attention)
                    Text(warning).font(Theme.font(.label)).foregroundStyle(theme.text).fixedSize(horizontal: false, vertical: true)
                }.accessibilityElement(children: .combine)
            }
        }
        SettingsCard("Shape and spacing", theme: theme) {
            slider("Corners", hint: "Buttons, cards and panels.", $state.appearance.cornerRadius, in: Appearance.cornerRadii, step: 1) {
                $0 == 0 ? "Square" : "\(Int($0)) pt"
            }
            slider("Spacing", hint: "The height of rows and buttons, and the room inside cards.", $state.appearance.spacing, in: Appearance.spacings, step: 0.05, format: percent)
            slider("Lines", hint: "How strong borders and dividers are.", $state.appearance.lineStrength, in: Appearance.lineStrengths, step: 0.25, format: percent)
            slider("Heading tint", hint: "The status color behind each heading of the board and list.", $state.appearance.laneTint, in: Appearance.laneTints, step: 0.01) {
                $0 == 0 ? "None" : percent($0)
            }
        }
        SettingsCard("Effects", theme: theme) {
            toggle("Transparency", hint: "Glass in the sidebar and floating panels, on macOS 26 and later.", $state.appearance.transparency)
            toggle("Shadows", hint: "Below cards and floating panels.", $state.appearance.shadows)
            toggle("Animations", hint: "Always off while Reduce Motion is on in System Settings.", $state.appearance.animations)
        }
        HStack {
            Spacer()
            Button("Restore default style") { state.appearance = look.withStandardStyle }
                .buttonStyle(.secondaryAction).disabled(look == look.withStandardStyle)
                .help("Colors, shape, spacing and effects of every theme. The theme, accent and fonts stay.")
        }
    }

    private func percent(_ value: Double) -> String { value.formatted(.percent.precision(.fractionLength(0))) }

    private func colorRow(_ role: ColorRole) -> some View {
        let changed = look.color(role, in: state.themeMode) != nil
        return HStack(spacing: 8) {
            Text(role.label).font(Theme.font(.body)).foregroundStyle(theme.text).lineLimit(1)
            Spacer(minLength: 4)
            if changed {
                Button { state.appearance.setColor(nil, for: role, in: state.themeMode) } label: {
                    GlyphIcon(.undo).foregroundStyle(theme.muted).iconButtonFrame().hoverHighlight(theme, cornerRadius: Theme.Radius.small)
                }.buttonStyle(.flat).help("Use the theme's color").accessibilityLabel("Reset \(role.label)")
            }
            ColorPicker(role.label, selection: Binding { role.color(in: theme) } set: {
                // Opening the color panel reports the current color, which is not a change.
                if Shade.hex($0) != Shade.hex(role.color(in: theme)) { state.appearance.setColor(Shade.hex($0), for: role, in: state.themeMode) }
            }, supportsOpacity: false).labelsHidden()
        }.frame(height: Theme.Size.row)
    }

    private func slider(_ title: String, hint: String, _ value: Binding<Double>, in range: ClosedRange<Double>, step: Double,
                        format: @escaping (Double) -> String) -> some View {
        SettingsRow(title, hint: hint, theme: theme) { SettingsSlider(title, value: value, in: range, step: step, theme: theme, format: format) }
    }

    private func toggle(_ title: String, hint: String, _ value: Binding<Bool>) -> some View {
        SettingsRow(title, hint: hint, theme: theme) { Toggle(title, isOn: value).labelsHidden().toggleStyle(SettingsSwitch(theme: theme)) }
    }
}
