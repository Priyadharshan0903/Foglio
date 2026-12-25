import SwiftUI

/// A choice in the pane beside a page. Its options take the place of the count
/// while the pointer is over the row.
struct SideRow: View {
    let label: String
    let icon: Glyph
    var count = 0
    let active: Bool
    var options: [DropdownOption] = []
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.theme) private var theme

    var body: some View {
        let showsOptions = hovering && !options.isEmpty
        Button(action: action) {
            HStack(spacing: 9) {
                GlyphIcon(icon).foregroundStyle(active ? theme.text : theme.muted)
                Text(label).font(Theme.font(.body, active ? .medium : .regular)).lineLimit(1)
                Spacer(minLength: 4)
                Text("\(count)").font(Theme.font(.caption)).monospacedDigit().foregroundStyle(theme.muted)
                    .contentTransition(.numericText()).motion(value: count).opacity(showsOptions || count == 0 ? 0 : 1)
            }
            .foregroundStyle(active ? theme.text : theme.muted)
            .padding(.horizontal, 9).frame(height: Theme.Size.row)
            .background(active ? theme.selected : .clear, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
            .hoverHighlight(theme, cornerRadius: Theme.Radius.control, active: !active)
        }
        .buttonStyle(.flat)
        .accessibilityLabel(count == 0 ? label : "\(label), \(count)").accessibilityAddTraits(active ? .isSelected : [])
        .overlay(alignment: .trailing) {
            if showsOptions { ThemedDropdown(title: "\(label) options", theme: theme, symbol: .ellipsis, options: options).padding(.trailing, 1) }
        }
        .onHover { hovering = $0 }
    }
}
