import SwiftUI

/// The theme and accent, colors on top of them, and the shape and effects of
/// the app.
struct AppearanceSettings: View {
    @Bindable var state: AppState
    private var theme: Theme { state.theme }
    private var look: Appearance { state.appearance }

    var body: some View {
        VStack(spacing: 28) {
            SettingsCard("Theme") {
                SettingsBlock {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 12)], spacing: 12) {
                        ForEach(ThemeMode.allCases) { themeSwatch($0) }
                    }.accessibilityElement(children: .contain).accessibilityLabel("Theme")
                }
                SettingsRow("Accent color", hint: "Main actions, links and today.") { accents }
            }
            SettingsCard("Colors", hint: "Changes apply to the \(state.themeMode.label) theme. Each theme keeps its own.") {
                SettingsBlock {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: Theme.scaled(230)), spacing: 36)], spacing: 4) {
                        ForEach(ColorRole.allCases) { colorRow($0) }
                    }
                    if let warning = theme.contrastWarning {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            GlyphIcon(.triangleAlert).foregroundStyle(theme.attention)
                            Text(warning).font(Theme.font(.label)).foregroundStyle(theme.text).fixedSize(horizontal: false, vertical: true)
                        }.accessibilityElement(children: .combine)
                    }
                }
            }
            SettingsCard("Shape and spacing") {
                slider("Corners", hint: "Buttons, cards and panels.", $state.appearance.cornerRadius, in: Appearance.cornerRadii, step: 1) {
                    $0 == 0 ? "Square" : "\(Int($0)) pt"
                }
                slider("Spacing", hint: "The height of rows and buttons, and the room inside cards.", $state.appearance.spacing, in: Appearance.spacings, step: 0.05, format: percent)
                slider("Lines", hint: "How strong borders and dividers are.", $state.appearance.lineStrength, in: Appearance.lineStrengths, step: 0.25, format: percent)
                slider("Status tint", hint: "The status color behind board lanes and list headings.", $state.appearance.laneTint, in: Appearance.laneTints, step: 0.01) {
                    $0 == 0 ? "None" : percent($0)
                }
            }
            SettingsCard("Effects") {
                SettingsToggle("Transparency", hint: "Liquid Glass in the sidebar, page headers, buttons and panels, on macOS 26 and later.", isOn: $state.appearance.transparency)
                if Glass.available {
                    slider("Glass", hint: "How clearly what is behind shows through.", $state.appearance.glassClarity, in: Appearance.glassClarities, step: 0.1) {
                        $0 < 0.3 ? "Frosted" : $0 > 0.7 ? "Clear" : "Balanced"
                    }
                }
                SettingsToggle("Shadows", hint: "Below cards and floating panels.", isOn: $state.appearance.shadows)
                SettingsToggle("Animations", hint: "Always off while Reduce Motion is on in System Settings.", isOn: $state.appearance.animations)
            }
            Button("Restore default style") { state.appearance = look.withStandardStyle }
                .buttonStyle(.secondaryAction).disabled(look == look.withStandardStyle)
                .help("Colors, shape, spacing and effects of every theme. The theme, accent and fonts stay.")
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .motion(Motion.fade, value: state.accent)
    }

    private var accents: some View {
        HStack(spacing: 6) {
            ForEach(AccentColor.allCases) { accentSwatch($0) }
            ColorPicker("Custom accent", selection: Binding { theme.accent } set: {
                if Shade.hex($0) != Shade.hex(theme.accent) { state.appearance.customAccent = Shade.hex($0) }
            }, supportsOpacity: false).labelsHidden().help("Choose any color")
        }.accessibilityElement(children: .contain).accessibilityLabel("Accent color")
    }

    private func accentSwatch(_ accent: AccentColor) -> some View {
        let selected = state.accent == accent && state.appearance.customAccent == nil
        let palette = state.themeMode.theme(accent: accent)
        return Button { state.accent = accent; state.appearance.customAccent = nil } label: {
            Circle().fill(palette.accent).frame(width: 20, height: 20)
                .overlay {
                    if selected { GlyphIcon(.check, .small).foregroundStyle(palette.onAccent) }
                }
                .padding(3).overlay { Circle().strokeBorder(selected ? palette.accentDeep : .clear, lineWidth: 1.5) }
                .contentShape(Circle())
        }.buttonStyle(.flat).modifier(SettingsFocus()).help(accent.label)
            .accessibilityLabel(accent.label).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func themeSwatch(_ mode: ThemeMode) -> some View {
        let palette = state.theme(for: mode)
        let selected = state.themeMode == mode
        return Button { state.themeMode = mode } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 0) {
                    VStack(spacing: 7) {
                        Circle().fill(palette.accent).frame(width: 6, height: 6)
                        RoundedRectangle(cornerRadius: 2).fill(palette.muted.opacity(0.5)).frame(width: 13, height: 3)
                        RoundedRectangle(cornerRadius: 2).fill(palette.muted.opacity(0.3)).frame(width: 13, height: 3)
                        Spacer(minLength: 0)
                    }.padding(.vertical, 12).frame(width: 28).background(palette.field)
                    VStack(alignment: .leading, spacing: 7) {
                        bar(palette.text, width: 44)
                        bar(palette.muted.opacity(0.7), width: 58)
                        HStack(spacing: 5) {
                            Circle().stroke(palette.accentDeep, lineWidth: 1).frame(width: 7, height: 7)
                            bar(palette.muted, width: 35)
                        }
                        RoundedRectangle(cornerRadius: 3).fill(palette.accent).frame(width: 30, height: 8)
                    }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: 78).background(palette.surface).clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control))
                HStack {
                    Text(mode.label).font(Theme.font(.caption, selected ? .semibold : .regular)).lineLimit(1)
                    Spacer(minLength: 2)
                    GlyphIcon(.circleCheck).foregroundStyle(theme.accentDeep)
                        .opacity(selected ? 1 : 0)
                }.foregroundStyle(theme.text)
            }.padding(9).background(selected ? theme.accentSoft.opacity(0.6) : theme.field)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card))
                .overlay { RoundedRectangle(cornerRadius: Theme.Radius.card).stroke(selected ? theme.accentDeep : theme.line, lineWidth: selected ? 1.5 : 1) }
        }.buttonStyle(.flat).modifier(SettingsFocus())
            .accessibilityLabel(mode.label).accessibilityAddTraits(selected ? .isSelected : [])
    }
    private func bar(_ color: Color, width: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 2).fill(color).frame(width: width, height: 3)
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
        SettingsRow(title, hint: hint) { SettingsSlider(title, value: value, in: range, step: step, format: format) }
    }
}
