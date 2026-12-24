import SwiftUI

struct SearchResult: Identifiable {
    enum Mark { case symbol(String), status(TaskBoardStatus) }
    let id: String
    let group: String
    let title: String
    var detail = ""
    let mark: Mark
    let run: () -> Void
}

/// Finds tasks, notes, pages and commands. Pure, so ranking can be tested.
enum SearchIndex {
    static let limit = 7

    /// Titles that start with the query, then titles that contain it, then
    /// matches anywhere else such as a description, ticket ID or label.
    static func rank<T>(_ items: [T], query: String, title: (T) -> String, matches: (T, String) -> Bool) -> [T] {
        guard !query.isEmpty else { return Array(items.prefix(limit)) }
        var groups: [[T]] = [[], [], []]
        for item in items where matches(item, query) {
            let name = title(item)
            let range = name.range(of: query, options: [.caseInsensitive, .diacriticInsensitive])
            groups[range == nil ? 2 : range!.lowerBound == name.startIndex ? 0 : 1].append(item)
        }
        return Array(groups.joined().prefix(limit))
    }
}

struct SearchPalette: View {
    @Bindable var state: AppState
    let store: Store
    let teamActive: Bool
    /// Other workspaces to switch to. Empty outside Foglio Dev.
    let workspaces: [SearchResult]
    @State private var query = ""
    @State private var cursor = 0
    @FocusState private var focused: Bool
    private var theme: Theme { state.theme }
    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var results: [SearchResult] {
        let text = trimmed
        func commands(_ items: [SearchResult]) -> [SearchResult] {
            text.isEmpty ? items : items.filter { $0.title.localizedCaseInsensitiveContains(text) || $0.detail.localizedCaseInsensitiveContains(text) }
        }
        let open = store.manuallyOrderedTasks.sorted { !$0.done && $1.done }
        let tasks = SearchIndex.rank(open, query: text, title: \.label) { $0.matches($1) }.prefix(text.isEmpty ? 4 : SearchIndex.limit)
            .map { task in
                SearchResult(id: "task-\(task.id)", group: "Tasks", title: task.label, detail: task.ticketID,
                             mark: .status(store.status(for: task))) { state.openTask(task) }
            }
        let notes = SearchIndex.rank(store.notes.sorted { $0.updatedAt > $1.updatedAt }, query: text, title: \.title) { $0.matches($1) }
            .prefix(text.isEmpty ? 3 : SearchIndex.limit).map { note in
                SearchResult(id: "note-\(note.id)", group: "Notes", title: note.title.isEmpty ? "Untitled" : note.title,
                             detail: note.folder.label, mark: .symbol("doc.text")) { state.openNote(note) }
            }
        let pages = Section.allCases.filter { $0 != .calendar || !teamActive }.enumerated().map { index, section in
            SearchResult(id: "page-\(section.rawValue)", group: "Go to", title: section.label,
                         detail: section == .settings ? "⌘," : "⌘\(index + 1)", mark: .symbol("arrow.right")) {
                state.search = ""; state.taskProject = nil; state.section = section
            }
        }
        let actions = [
            SearchResult(id: "new-task", group: "Actions", title: "New task", mark: .symbol("plus")) { state.createTask(in: store) },
            SearchResult(id: "new-note", group: "Actions", title: "New note", detail: "⌘N", mark: .symbol("square.and.pencil")) {
                state.openNote(store.newNote(in: .scratch), startWriting: true)
            },
            SearchResult(id: "quick-note", group: "Actions", title: "Quick note", detail: "⇧⌘Space", mark: .symbol("note.text")) {
                state.openQuickNote(in: store)
            }
        ]
        if text.isEmpty { return actions + tasks + notes + pages + workspaces }
        let quick = QuickTask(text)
        let create = SearchResult(id: "create", group: "Create", title: "New task “\(quick.title)”", detail: quick.detail, mark: .symbol("plus")) {
            state.createTask(in: store, quick: quick)
        }
        return tasks + notes + commands(actions) + commands(pages) + commands(workspaces) + [create]
    }

    var body: some View {
        let results = results
        ZStack(alignment: .top) {
            Color.black.opacity(theme.isDark ? 0.45 : 0.22).contentShape(Rectangle())
                .onTapGesture { state.searching = false }.accessibilityHidden(true)
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(theme.muted)
                    TextField("Search or type a new task", text: $query).textFieldStyle(.plain).focused($focused)
                        .onSubmit { choose(results) }
                        .onChange(of: query) { _, _ in cursor = 0 }
                }
                .font(Typo.sans(14.5)).foregroundStyle(theme.text).padding(.horizontal, 16).frame(height: 48)
                Divider().overlay(theme.line)
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(results.enumerated()), id: \.element.id) { index, result in
                                if index == 0 || results[index - 1].group != result.group {
                                    Text(result.group).font(Typo.sans(11, .medium)).foregroundStyle(theme.muted)
                                        .padding(.horizontal, 10).padding(.top, index == 0 ? 4 : 12).padding(.bottom, 4)
                                        .accessibilityAddTraits(.isHeader)
                                }
                                row(result, active: index == cursor) { cursor = index; choose(results) }
                                    .id(result.id).onHover { if $0 { cursor = index } }
                            }
                        }.padding(8)
                    }
                    .frame(maxHeight: 430).fixedSize(horizontal: false, vertical: true)
                    .onChange(of: cursor) { _, next in if results.indices.contains(next) { proxy.scrollTo(results[next].id) } }
                }
            }
            .frame(width: 580)
            .background(theme.raised).clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(theme.line) }
            .shadow(theme.shadowFloat).padding(.top, 88)
            .onKeyPress(keys: [.upArrow, .downArrow]) { key in
                guard !results.isEmpty else { return .handled }
                cursor = (cursor + (key.key == .downArrow ? 1 : -1) + results.count) % results.count
                return .handled
            }
            .onExitCommand { state.searching = false }
            .accessibilityElement(children: .contain).accessibilityLabel("Search").accessibilityAddTraits(.isModal)
        }
        .tint(theme.accentDeep).onAppear { focused = true }
    }

    private func choose(_ results: [SearchResult]) {
        guard results.indices.contains(cursor) else { return }
        state.searching = false
        results[cursor].run()
    }

    private func row(_ result: SearchResult, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                switch result.mark {
                case .symbol(let name): Image(systemName: name).font(.system(size: 12)).foregroundStyle(theme.muted).frame(width: 16)
                case .status(let status): StatusMark(status: status)
                }
                Text(result.title).font(Typo.sans(13)).foregroundStyle(theme.text).lineLimit(1)
                Spacer(minLength: 12)
                Text(result.detail).font(Typo.sans(11.5)).monospacedDigit().foregroundStyle(theme.muted).lineLimit(1)
            }
            .padding(.horizontal, 10).frame(height: 32)
            .background(active ? theme.selected : .clear, in: RoundedRectangle(cornerRadius: 6))
        }.buttonStyle(.flat).accessibilityAddTraits(active ? .isSelected : [])
    }
}
