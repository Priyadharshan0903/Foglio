import SwiftUI

/// Fonts and text sizes. The page itself is the interface preview, and the
/// sample shows what a note looks like.
struct TextSettings: View {
    @Bindable var state: AppState
    private var theme: Theme { state.theme }
    private var look: Appearance { state.appearance }

    var body: some View {
        VStack(spacing: 20) {
            SettingsCard("App", theme: theme) {
                SettingsRow("Font", hint: "Menus, lists, buttons and titles.", theme: theme) {
                    fontPicker("App font", Typeface.text, selected: look.interfaceFont) { state.appearance.interfaceFont = $0 }
                }
                SettingsRow("Text size", hint: "Icons and buttons grow with the text.", theme: theme) {
                    SettingsSlider("Text size", value: $state.appearance.textScale, in: Appearance.textScales, step: 0.05, theme: theme) {
                        $0.formatted(.percent.precision(.fractionLength(0)))
                    }
                }
            }
            SettingsCard("Notes and task descriptions", theme: theme) {
                NoteSample(theme: theme)
                SettingsRow("Font", hint: "Used while you write and read.", theme: theme) {
                    fontPicker("Note font", Typeface.text, selected: look.noteFont, follow: true) { state.appearance.noteFont = $0 }
                }
                SettingsRow("Text size", hint: "Headings and code keep their proportions.", theme: theme) {
                    SettingsSlider("Note text size", value: $state.appearance.noteSize, in: Appearance.noteSizes, step: 1, theme: theme) { "\(Int($0)) pt" }
                }
                SettingsRow("Line spacing", hint: "The space between lines of text.", theme: theme) {
                    SettingsSlider("Line spacing", value: $state.appearance.noteLineSpacing, in: Appearance.lineSpacings, step: 1, theme: theme) { "\(Int($0)) pt" }
                }
                SettingsRow("Text width", hint: "The longest line in a note. Wider windows keep the text centered.", theme: theme) {
                    SettingsSlider("Text width", value: $state.appearance.noteWidth, in: Appearance.noteWidths, step: 40, theme: theme) {
                        $0 == Appearance.noteWidths.upperBound ? "Full" : "\(Int($0)) pt"
                    }
                }
                SettingsRow("Code font", hint: "Code blocks, inline code and the Markdown source.", theme: theme) {
                    fontPicker("Code font", Typeface.code, selected: look.codeFont) { state.appearance.codeFont = $0 }
                }
            }
            HStack {
                Spacer()
                Button("Restore default fonts and sizes") { state.appearance = look.withStandardText }
                    .buttonStyle(.secondaryAction).disabled(look == look.withStandardText)
            }
        }
    }

    private func fontPicker(_ title: String, _ faces: [Typeface], selected: Typeface?, choose: @escaping (Typeface) -> Void) -> some View {
        fontPicker(title, faces, selected: selected, follow: false) { if let face = $0 { choose(face) } }
    }

    private func fontPicker(_ title: String, _ faces: [Typeface], selected: Typeface?, follow: Bool, choose: @escaping (Typeface?) -> Void) -> some View {
        ThemedDropdown(title: title, theme: theme, value: selected?.label ?? "Same as app", field: true, search: "Find a font",
                       options: (follow ? [DropdownOption("Same as app", selected: selected == nil) { choose(nil) }] : [])
                           + faces.map { face in DropdownOption(face.label, selected: face == selected, face: face) { choose(face) } })
            .frame(width: Theme.scaled(220))
    }
}

/// The system slider with its value beside it.
struct SettingsSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let theme: Theme
    let format: (Double) -> String

    init(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double, theme: Theme, format: @escaping (Double) -> String) {
        self.title = title; _value = value; self.range = range; self.step = step; self.theme = theme; self.format = format
    }

    // Rounded, so that steps such as 0.05 do not collect tiny errors.
    private var steps: Binding<Double> { Binding { (value / step).rounded() } set: { value = ($0 * step * 100).rounded() / 100 } }

    var body: some View {
        HStack(spacing: 12) {
            Slider(value: steps, in: (range.lowerBound / step).rounded()...(range.upperBound / step).rounded()) { Text(title) }
                .labelsHidden().tint(theme.accent).frame(width: 160).accessibilityValue(format(value))
            Text(format(value)).font(Theme.font(.label)).monospacedDigit().foregroundStyle(theme.muted)
                .frame(width: Theme.scaled(48), alignment: .trailing)
        }
    }
}

/// Text drawn with the same attributes as the editor.
private struct NoteSample: View {
    let theme: Theme
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            line("Launch notes", .heading)
            line("Six product pages go live on Monday. Confirm the final prices and photography before then.", .body).padding(.top, 6)
            line("let pages = 6", .codeBlock).padding(.top, 10)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.field, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
        .accessibilityElement(children: .combine).accessibilityLabel("Preview")
    }

    private func line(_ text: String, _ style: NoteStyle) -> some View {
        let attributes = NoteDocument.attributes(for: style, color: NSColor(theme.text))
        return Text(text).font(Font(attributes[.font] as! NSFont as CTFont)).foregroundStyle(theme.text)
            .lineSpacing(Appearance.current.noteLineSpacing).fixedSize(horizontal: false, vertical: true)
    }
}
