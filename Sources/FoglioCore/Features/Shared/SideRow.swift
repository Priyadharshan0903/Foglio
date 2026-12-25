import SwiftUI

/// A choice in the pane beside a page. The current one has a soft accent, a
/// step quieter than the page selected in the sidebar. Its options take the place of the count
/// while the pointer is over the row or they have keyboard focus.
struct SideRow: View {
    let label: String
    let icon: Glyph
    var count = 0
    let active: Bool
    var options: [DropdownOption] = []
    let action: () -> Void
    @State private var hovering = false
    @FocusState private var optionsFocused: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        let showsOptions = (hovering || optionsFocused) && !options.isEmpty
        Button(action: action) {
            HStack(spacing: 9) {
                GlyphIcon(icon).foregroundStyle(active ? theme.accentDeep : theme.muted)
                Text(label).font(Theme.font(.body, active ? .medium : .regular)).lineLimit(1)
                Spacer(minLength: 4)
                if count > 0 {
                    Text("\(count)").font(Theme.font(.caption)).monospacedDigit().foregroundStyle(theme.muted)
                        .contentTransition(.numericText()).motion(value: count).opacity(showsOptions ? 0 : 1)
                }
            }
            .foregroundStyle(active ? theme.accentDeep : theme.text)
            .padding(.horizontal, 9).frame(height: Theme.Size.row)
            .background(active ? theme.accentSoft : .clear, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
            .hoverHighlight(theme, cornerRadius: Theme.Radius.control, active: !active)
        }
        .buttonStyle(.flat)
        .accessibilityLabel(count == 0 ? label : "\(label), \(count)").accessibilityAddTraits(active ? .isSelected : [])
        .overlay(alignment: .trailing) {
            if !options.isEmpty {
                ThemedDropdown(title: "\(label) options", theme: theme, symbol: .ellipsis, options: options)
                    .focused($optionsFocused).padding(.trailing, 1)
                    .opacity(showsOptions ? 1 : 0).allowsHitTesting(showsOptions).accessibilityHidden(false)
            }
        }
        .onHover { hovering = $0 }
    }
}
