import SwiftUI

/// The top of every page: a title with a line of context, then the page's main
/// actions.
struct PageHeader<Mark: View, Actions: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder let mark: Mark
    @ViewBuilder let actions: Actions
    @Environment(\.theme) private var theme
    @Environment(\.sidebarVisible) private var sidebarVisible

    var body: some View {
        HStack(spacing: 12) {
            if !sidebarVisible.wrappedValue {
                // Leaves room for the native window controls.
                SidebarToggle().padding(.leading, 62).transition(.opacity)
            }
            mark
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(Theme.font(.title, .semibold)).foregroundStyle(theme.text).accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle).font(Theme.font(.body)).monospacedDigit().foregroundStyle(theme.muted)
                }
            }
            .lineLimit(1).allowsHitTesting(false)
            Spacer(minLength: 12)
            HStack(spacing: 8) { actions }.fixedSize()
        }
        .padding(.leading, Theme.Size.gutter).padding(.trailing, 16)
        .frame(maxWidth: .infinity, alignment: .leading).frame(height: Theme.Size.header)
        .background { TitleBarArea().accessibilityHidden(true) }
    }
}

extension PageHeader where Mark == EmptyView {
    init(_ title: String, subtitle: String? = nil, @ViewBuilder actions: () -> Actions) {
        self.init(title: title, subtitle: subtitle, mark: { EmptyView() }, actions: actions)
    }
}

/// The row under a page's title for its views and filters. The line below it
/// carries the mark of the selected tab.
struct PageToolbar<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.theme) private var theme
    var body: some View {
        HStack(spacing: 8) { content }
            .padding(.leading, Theme.Size.gutter - PageTab.inset).padding(.trailing, 16)
            .frame(maxWidth: .infinity, alignment: .leading).frame(height: Theme.Size.bar)
            .overlay(alignment: .bottom) { PageLine() }
    }
}

struct PageLine: View {
    @Environment(\.theme) private var theme
    var body: some View { Rectangle().fill(theme.line).frame(height: 1).accessibilityHidden(true) }
}

/// Between columns. A shape stays below the page header, where a color fill
/// would run up behind it.
struct ColumnLine: View {
    @Environment(\.theme) private var theme
    var body: some View { Rectangle().fill(theme.line).frame(width: 1).accessibilityHidden(true) }
}

/// Shows or hides the sidebar. Lives in the sidebar, or in the page header
/// while the sidebar is hidden.
struct SidebarToggle: View {
    @Environment(\.theme) private var theme
    @Environment(\.sidebarVisible) private var visible
    var body: some View {
        Button { Motion.perform { visible.wrappedValue.toggle() } } label: {
            GlyphIcon(.panelLeft).foregroundStyle(theme.muted)
                .iconButtonFrame().hoverHighlight(theme, cornerRadius: Theme.Radius.control)
        }
        .buttonStyle(.flat).help(visible.wrappedValue ? "Hide sidebar (⌃⌘S)" : "Show sidebar (⌃⌘S)")
        .accessibilityLabel(visible.wrappedValue ? "Hide sidebar" : "Show sidebar")
    }
}

private struct SidebarVisibleKey: EnvironmentKey { static let defaultValue: Binding<Bool> = .constant(true) }
extension EnvironmentValues {
    var sidebarVisible: Binding<Bool> {
        get { self[SidebarVisibleKey.self] }
        set { self[SidebarVisibleKey.self] = newValue }
    }
}

/// A shortcut shown inside the control it belongs to.
struct KeyBadge: View {
    let shortcut: String
    init(_ shortcut: String) { self.shortcut = shortcut }
    @Environment(\.theme) private var theme
    var body: some View {
        ShortcutLabel(shortcut).font(Theme.font(.caption, .medium)).foregroundStyle(theme.muted)
            .padding(.horizontal, 5).frame(height: Theme.scaled(18))
            .background(theme.selected, in: RoundedRectangle(cornerRadius: Theme.Radius.small)).accessibilityHidden(true)
    }
}

/// Filters the current page. ⌘F moves the caret here.
struct PageFilterField: View {
    @Bindable var state: AppState
    let placeholder: String
    var width: CGFloat = 220
    /// Narrower windows shrink the field before anything else is cut off.
    private let minWidth: CGFloat = 100
    @Environment(\.theme) private var theme
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 7) {
            GlyphIcon(.search).foregroundStyle(theme.muted)
            TextField(placeholder, text: $state.search, prompt: Text(placeholder).foregroundStyle(theme.muted)).textFieldStyle(.plain)
                .font(Theme.font(.label)).foregroundStyle(theme.text).focused($focused).onSubmit { focused = false }
            // Without this a filter can be left applied with no obvious way back.
            if !state.search.isEmpty {
                Button { state.search = ""; focused = false } label: {
                    GlyphIcon(.x, .small).foregroundStyle(theme.muted).frame(width: 16, height: 16)
                }.buttonStyle(.flat).help("Clear filter (Esc)").accessibilityLabel("Clear filter")
            } else if !focused { KeyBadge("⌘F") }
        }
        .padding(.horizontal, 9).frame(minWidth: minWidth, idealWidth: width, maxWidth: width).frame(height: Theme.Size.control)
        .glassControl(theme.raised, line: theme.line, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous).strokeBorder(focused ? theme.accentDeep : .clear).allowsHitTesting(false) }
        // The whole field takes the click, not only the text line inside it.
        .contentShape(Rectangle()).onTapGesture { focused = true }
        .onChange(of: state.searchFocusRequests) { _, _ in focused = true }
        .help("Filter this page (⌘F)")
    }
}

private enum PageTab { static let inset: CGFloat = 10 }

/// Tabs for switching between views of the same page. The line under the
/// selected one slides between them.
struct PageTabs<Value: Hashable>: View {
    @Binding var selection: Value
    let tabs: [(value: Value, label: String, symbol: Glyph)]
    @Environment(\.theme) private var theme
    @FocusState private var focused: Value?
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 2) {
            ForEach(tabs, id: \.value) { tab in
                Button { selection = tab.value } label: { label(tab.label, tab.symbol, active: tab.value == selection, focused: tab.value == focused) }
                    .buttonStyle(.flat).focused($focused, equals: tab.value).focusEffectDisabled()
                    .accessibilityLabel(tab.label).accessibilityAddTraits(tab.value == selection ? .isSelected : [])
            }
        }
        .motion(value: selection)
        .accessibilityElement(children: .contain)
        .onMoveCommand { direction in
            guard let index = tabs.firstIndex(where: { $0.value == focused ?? selection }) else { return }
            let next = direction == .left ? index - 1 : direction == .right ? index + 1 : index
            guard tabs.indices.contains(next), next != index else { return }
            selection = tabs[next].value; focused = tabs[next].value
        }
    }

    private func label(_ title: String, _ symbol: Glyph, active: Bool, focused: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
        return HStack(spacing: 7) {
            GlyphIcon(symbol)
            Text(title).font(Theme.font(.body, .medium)).fixedSize()
        }
        .foregroundStyle(active ? theme.text : theme.muted)
        .padding(.horizontal, PageTab.inset).frame(height: Theme.Size.control)
        .hoverHighlight(theme, cornerRadius: Theme.Radius.control, active: !active)
        .overlay { shape.strokeBorder(focused ? theme.accentDeep : .clear, lineWidth: 1.5) }
        .frame(height: Theme.Size.bar)
        .overlay(alignment: .bottom) {
            if active {
                Capsule().fill(theme.accentDeep).frame(height: 2).padding(.horizontal, PageTab.inset)
                    .matchedGeometryEffect(id: "line", in: namespace)
            }
        }
        .contentShape(Rectangle())
    }
}
