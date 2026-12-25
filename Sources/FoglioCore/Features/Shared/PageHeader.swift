import SwiftUI

/// The bar at the top of every page: a title, then the page's own controls.
struct PageHeader<Title: View, Controls: View>: View {
    static var height: CGFloat { 44 }
    @Environment(\.theme) private var theme
    @Environment(\.sidebarVisible) private var sidebarVisible
    @ViewBuilder let title: Title
    @ViewBuilder let controls: Controls

    var body: some View {
        HStack(spacing: 12) {
            if !sidebarVisible.wrappedValue {
                // Leaves room for the native window controls.
                SidebarToggle().padding(.leading, 62).transition(.opacity)
            }
            title.font(Typo.sans(13, .semibold)).foregroundStyle(theme.text).lineLimit(1).accessibilityAddTraits(.isHeader)
                .allowsHitTesting(false)
            controls
        }
        .padding(.leading, 20).padding(.trailing, 10)
        .frame(maxWidth: .infinity, alignment: .leading).frame(height: Self.height)
        .background { TitleBarArea().accessibilityHidden(true) }
        .overlay(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1) }
    }
}

/// Shows or hides the sidebar. Lives in the sidebar, or in the page header
/// while the sidebar is hidden.
struct SidebarToggle: View {
    @Environment(\.theme) private var theme
    @Environment(\.sidebarVisible) private var visible
    var body: some View {
        Button { Motion.perform { visible.wrappedValue.toggle() } } label: {
            Image(systemName: "sidebar.left").font(.system(size: 13)).foregroundStyle(theme.muted)
                .frame(width: 28, height: 26).hoverHighlight(theme, cornerRadius: 6)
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

/// Filters the current page. ⌘F moves the caret here.
struct PageFilterField: View {
    @Bindable var state: AppState
    let placeholder: String
    var width: CGFloat = 190
    /// Narrower windows shrink the field before anything else is cut off.
    private let minWidth: CGFloat = 100
    @Environment(\.theme) private var theme
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "line.3.horizontal.decrease").font(.system(size: 11)).foregroundStyle(theme.muted).accessibilityHidden(true)
            TextField(placeholder, text: $state.search, prompt: Text(placeholder).foregroundStyle(theme.muted)).textFieldStyle(.plain)
                .font(Typo.sans(12)).foregroundStyle(theme.text).focused($focused).onSubmit { focused = false }
            // Without this a filter can be left applied with no obvious way back.
            if !state.search.isEmpty {
                Button { state.search = ""; focused = false } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .medium)).foregroundStyle(theme.muted).frame(width: 16, height: 16)
                }.buttonStyle(.flat).help("Clear filter (Esc)").accessibilityLabel("Clear filter")
            }
        }
        .padding(.horizontal, 9).frame(minWidth: minWidth, idealWidth: width, maxWidth: width).frame(height: 28)
        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(focused ? theme.accentDeep : theme.line) }
        // The whole field takes the click, not only the text line inside it.
        .contentShape(Rectangle()).onTapGesture { focused = true }
        .onChange(of: state.searchFocusRequests) { _, _ in focused = true }
        .help("Filter this page (⌘F)")
    }
}

/// Text tabs for switching between views of the same page.
struct PageTabs<Value: Hashable>: View {
    @Binding var selection: Value
    let tabs: [(value: Value, label: String, symbol: String?, count: Int?)]
    @Environment(\.theme) private var theme
    @FocusState private var focused: Value?
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 2) {
            ForEach(tabs, id: \.value) { tab in
                let active = tab.value == selection
                Button { selection = tab.value } label: {
                    HStack(spacing: 6) {
                        if let symbol = tab.symbol { Image(systemName: symbol).font(.system(size: 11)) }
                        Text(tab.label).font(Typo.sans(12, .medium)).fixedSize()
                        if let count = tab.count { Text("\(count)").font(Typo.sans(11)).monospacedDigit().foregroundStyle(theme.muted) }
                    }
                    .foregroundStyle(active ? theme.text : theme.muted).padding(.horizontal, 9).frame(height: 26)
                    .background { if active { Color.clear.selectionHighlight(theme, in: namespace) } }
                    .hoverHighlight(theme, cornerRadius: 6, active: !active)
                    .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(focused == tab.value ? theme.accentDeep : .clear, lineWidth: 1.5) }
                }
                .buttonStyle(.flat).focused($focused, equals: tab.value).focusEffectDisabled()
                .accessibilityLabel(tab.count.map { "\(tab.label), \($0)" } ?? tab.label)
                .accessibilityAddTraits(active ? .isSelected : [])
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
}
