import Foundation

struct SearchResult: Identifiable {
    enum Mark { case symbol(String), status(TaskBoardStatus) }
    enum Action {
        case openTask(TaskItem), openNote(Note), openPage(Section)
        case newTask(QuickTask?), newNote, quickNote
        case switchWorkspace(() -> Void)
    }
    let id: String
    let group: String
    let title: String
    var detail = ""
    var shortcut = ""
    let mark: Mark
    let action: Action
}

/// Decides what search lists and in which order. The view only draws it.
enum SearchIndex {
    static let limit = 7

    @MainActor
    static func results(for text: String, in store: Store, teamActive: Bool, workspaces: [SearchResult] = []) -> [SearchResult] {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let tasks = tasks(matching: query, in: store), notes = notes(matching: query, in: store)
        let pages = pages(teamActive: teamActive)
        guard !query.isEmpty else { return actions + tasks.prefix(4) + notes.prefix(3) + pages + workspaces }
        let commands = (actions + pages + workspaces).filter {
            $0.title.matchRange(of: query) != nil || $0.detail.matchRange(of: query) != nil
        }
        return tasks + notes + commands + [create(QuickTask(query))]
    }

    /// Titles that start with the query, then titles that contain it, then
    /// matches anywhere else such as a description, ticket ID or label.
    static func rank<T>(_ items: [T], query: String, title: (T) -> String, matches: (T, String) -> Bool) -> [T] {
        guard !query.isEmpty else { return Array(items.prefix(limit)) }
        var starting: [T] = [], containing: [T] = [], elsewhere: [T] = []
        for item in items where matches(item, query) {
            let name = title(item)
            guard let range = name.matchRange(of: query) else { elsewhere.append(item); continue }
            if range.lowerBound == name.startIndex { starting.append(item) } else { containing.append(item) }
        }
        return Array((starting + containing + elsewhere).prefix(limit))
    }

    @MainActor
    private static func tasks(matching query: String, in store: Store) -> [SearchResult] {
        let openFirst = store.manuallyOrderedTasks.sorted { !$0.done && $1.done }
        return rank(openFirst, query: query, title: \.label) { $0.matches($1) }.map { task in
            SearchResult(id: "task-\(task.id)", group: "Tasks", title: task.label, detail: task.ticketID,
                         mark: .status(store.status(for: task)), action: .openTask(task))
        }
    }

    @MainActor
    private static func notes(matching query: String, in store: Store) -> [SearchResult] {
        let recentFirst = store.notes.sorted { $0.updatedAt > $1.updatedAt }
        return rank(recentFirst, query: query, title: \.title) { $0.matches($1) }.map { note in
            SearchResult(id: "note-\(note.id)", group: "Notes", title: note.title.isEmpty ? "Untitled" : note.title,
                         detail: note.folder.label, mark: .symbol("doc.text"), action: .openNote(note))
        }
    }

    private static func pages(teamActive: Bool) -> [SearchResult] {
        func page(_ section: Section, _ shortcut: String) -> SearchResult {
            SearchResult(id: "page-\(section.rawValue)", group: "Go to", title: section.label, shortcut: shortcut,
                         mark: .symbol("arrow.right"), action: .openPage(section))
        }
        return Section.primaryItems(teamActive: teamActive).enumerated().map { page($1, "⌘\($0 + 1)") }
            + [page(.settings, "⌘,")]
    }

    private static let actions = [
        SearchResult(id: "new-task", group: "Actions", title: "New task", mark: .symbol("plus"), action: .newTask(nil)),
        SearchResult(id: "new-note", group: "Actions", title: "New note", shortcut: "⌘N",
                     mark: .symbol("square.and.pencil"), action: .newNote),
        SearchResult(id: "quick-note", group: "Actions", title: "Quick note", shortcut: "⇧⌘Space",
                     mark: .symbol("note.text"), action: .quickNote)
    ]

    private static func create(_ quick: QuickTask) -> SearchResult {
        SearchResult(id: "create", group: "Create", title: "New task “\(quick.title)”", detail: quick.detail,
                     mark: .symbol("plus"), action: .newTask(quick))
    }
}
