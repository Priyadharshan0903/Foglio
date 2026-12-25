import SwiftUI

/// Search over the window (⌘K). Only typing or a library change searches again,
/// because the highlighted row lives in `SearchPanel`.
struct SearchPalette: View {
    let state: AppState
    let store: Store
    let teamActive: Bool
    /// Other workspaces to switch to. Empty outside Foglio Dev.
    let workspaces: [SearchResult]
    @State private var query = ""
    private var theme: Theme { state.theme }

    var body: some View {
        let results = SearchIndex.results(for: query, in: store, teamActive: teamActive, workspaces: workspaces)
        GeometryReader { geometry in
            ZStack(alignment: .top) {
                Color.black.opacity(theme.isDark ? 0.3 : Glass.available ? 0.06 : 0.18).contentShape(Rectangle())
                    .onTapGesture { state.searching = false }.accessibilityHidden(true)
                SearchPanel(query: $query, theme: theme, results: results, choose: choose, close: { state.searching = false })
                    .frame(width: Theme.scaled(600))
                    // Centred at its full height, so the field stays put as results change.
                    .padding(.top, max(44, (geometry.size.height - 494) / 2))
            }
        }
        .ignoresSafeArea()
        .tint(theme.accentDeep)
    }

    private func choose(_ result: SearchResult) {
        state.searching = false
        switch result.action {
        case .openTask(let task): state.openTask(task)
        case .openNote(let note): state.openNote(note)
        case .openPage(let section): state.search = ""; state.taskProject = nil; state.section = section
        case .newTask(let quick): state.createTask(in: store, quick: quick)
        case .newNote: state.openNote(store.newNote(in: .scratch), startWriting: true)
        case .quickNote: state.openQuickNote(in: store)
        case .switchWorkspace(let run): run()
        }
    }
}

/// The search field and its results, with the row the arrow keys are on.
private struct SearchPanel: View {
    @Binding var query: String
    let theme: Theme
    let results: [SearchResult]
    let choose: (SearchResult) -> Void
    let close: () -> Void
    @State private var cursor = 0
    @FocusState private var focused: Bool

    var body: some View {
        GlassGroup {
            VStack(spacing: 8) {
                field.glassPanel(theme, cornerRadius: Theme.Radius.pill, film: .search)
                list.glassPanel(theme, cornerRadius: Theme.Radius.pill, film: .search)
            }
        }
        .onKeyPress(keys: [.upArrow, .downArrow]) { key in
            guard !results.isEmpty else { return .handled }
            cursor = (cursor + (key.key == .downArrow ? 1 : -1) + results.count) % results.count
            return .handled
        }
        .onExitCommand(perform: close)
        .accessibilityElement(children: .contain).accessibilityLabel("Search").accessibilityAddTraits(.isModal)
        .task { await takeKeyboard() }
    }

    /// Asks until the field has the keyboard. A single request is dropped when
    /// it comes before the field is ready, and typing then goes nowhere.
    private func takeKeyboard() async {
        for _ in 0..<100 where !focused {
            focused = true
            do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
        }
    }

    /// Draws its own prompt, because the system fades one on glass until it is
    /// hard to read.
    private var field: some View {
        HStack(spacing: 10) {
            GlyphIcon(.search).foregroundStyle(theme.muted)
            TextField("Search", text: $query, prompt: Text(verbatim: "")).textFieldStyle(.plain).focused($focused)
                .background(alignment: .leading) {
                    if query.isEmpty {
                        Text("Search or type a new task").foregroundStyle(theme.muted).lineLimit(1).accessibilityHidden(true)
                    }
                }
                .accessibilityLabel("Search or type a new task")
                .onSubmit(chooseCurrent)
                .onChange(of: query) { _, _ in cursor = 0 }
        }
        .font(Theme.font(.heading)).foregroundStyle(theme.text).padding(.horizontal, 18).frame(height: Theme.scaled(48))
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(results.enumerated()), id: \.element.id) { index, result in
                        if index == 0 || results[index - 1].group != result.group {
                            Text(result.group).font(Theme.font(.caption, .medium)).foregroundStyle(theme.muted)
                                .padding(.horizontal, 10).padding(.top, index == 0 ? 4 : 12).padding(.bottom, 4)
                                .accessibilityAddTraits(.isHeader)
                        }
                        row(result, active: index == cursor) { choose(result) }
                            .id(result.id).onHover { if $0 { cursor = index } }
                    }
                }.padding(8)
            }
            .frame(maxHeight: 430).fixedSize(horizontal: false, vertical: true)
            .motion(Motion.fade, value: results.map(\.id))
            .onChange(of: cursor) { _, next in if results.indices.contains(next) { proxy.scrollTo(results[next].id) } }
        }
    }

    private func chooseCurrent() {
        guard results.indices.contains(cursor) else { return }
        choose(results[cursor])
    }

    private func row(_ result: SearchResult, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                switch result.mark {
                case .symbol(let name): GlyphIcon(name).foregroundStyle(theme.muted).frame(width: 16)
                case .status(let status): StatusMark(status: status)
                }
                Text(result.title).font(Theme.font(.body)).foregroundStyle(theme.text).lineLimit(1)
                Spacer(minLength: 12)
                Group {
                    if result.shortcut.isEmpty { Text(result.detail).lineLimit(1) } else { ShortcutLabel(result.shortcut) }
                }.font(Theme.font(.label)).monospacedDigit().foregroundStyle(theme.muted)
            }
            .padding(.horizontal, 10).frame(height: Theme.Size.row)
            .background(active ? theme.selected : .clear, in: RoundedRectangle(cornerRadius: Theme.Radius.pill * 0.6, style: .continuous))
        }.buttonStyle(.flat).accessibilityAddTraits(active ? .isSelected : [])
    }
}
