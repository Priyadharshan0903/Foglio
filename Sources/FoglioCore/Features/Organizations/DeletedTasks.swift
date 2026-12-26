#if FOGLIO_DEV
import SwiftUI

/// A team's deleted tasks, which stay on the server until someone deletes them for good.
struct DeletedTasks: View {
    @Bindable var state: AppState
    let session: WorkspaceSession
    @State private var trash: TeamTrash?
    @State private var error: String?
    @State private var working = false
    @State private var deleting: TeamTrash.Item?
    @Environment(\.theme) private var theme
    private var query: String { state.search.trimmingCharacters(in: .whitespaces) }
    private var ticketKey: String { session.activeTeam?.ticketKey ?? "" }

    var body: some View {
        let items = (trash?.items ?? []).filter { $0.matches(query, ticketKey: ticketKey) }
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let error {
                    NoticeBar(error) { Button("Try again") { Task { await load() } }.disabled(working) }.padding(.horizontal, 10).padding(.bottom, 8)
                }
                if !items.isEmpty {
                    LazyVStack(spacing: 0) {
                        ForEach(items) { item in
                            DeletedTaskRow(item: item, ticketKey: ticketKey, restore: { change(item) { await session.restoreTask($0) } }, delete: { deleting = item })
                                .disabled(working)
                        }
                    }
                    if trash?.hasMore == true, query.isEmpty {
                        Text("Only the tasks that were deleted last are shown.").font(Theme.font(.label)).foregroundStyle(theme.muted).padding(10)
                    }
                } else if trash != nil {
                    empty.frame(maxWidth: .infinity).padding(.top, 120)
                } else if error == nil {
                    ProgressView().controlSize(.small).accessibilityLabel("Loading deleted tasks").frame(maxWidth: .infinity).padding(.top, 120)
                }
            }.padding(.horizontal, Theme.Size.gutter - 10).padding(.vertical, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .pageBar(theme) { header }
        .background(theme.page)
        .task { await load() }
        .confirmationDialog("Delete “\(deleting?.task.fields.title ?? "")” for good?",
                            isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } }, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if let deleting { change(deleting) { await session.eraseTask($0) } } }
        } message: {
            Text("The task and its history are erased for everyone in the team. This can’t be undone.")
        }
    }

    private var header: some View {
        PageHeader(title: "Recently deleted", subtitle: subtitle) {
            Button { state.showingDeletedTasks = false } label: {
                GlyphIcon(.arrowLeft).foregroundStyle(theme.muted).iconButtonFrame().hoverHighlight(theme, cornerRadius: Theme.Radius.control)
            }.buttonStyle(.flat).help("Back to tasks (Esc)").accessibilityLabel("Back to tasks").padding(.leading, -6)
        } actions: {
            PageFilterField(state: state, placeholder: "Filter deleted tasks", width: 200)
        }
        .overlay(alignment: .bottom) { PageLine() }
    }

    private var subtitle: String {
        guard let trash else { return "Kept until deleted for good" }
        let count = trash.items.count
        let tasks = count == 0 ? "No tasks" : count == 1 ? "1 task" : "\(count)\(trash.hasMore ? "+" : "") tasks"
        return tasks + " · kept until deleted for good"
    }

    @ViewBuilder private var empty: some View {
        if query.isEmpty {
            EmptyMessage("No deleted tasks", "Tasks that anyone in the team deletes are kept here.")
        } else {
            EmptyMessage("No matching tasks", "Change or clear the filter to see more.") {
                Button("Clear filter") { state.search = "" }.buttonStyle(.secondaryAction)
            }
        }
    }

    private func load() async {
        switch await session.trash() {
        case .success(let list): Motion.perform { trash = list }; error = nil
        case .failure(let problem): error = problem.message
        case nil: break
        }
    }

    /// The list is loaded again even after a failure, because someone else may have been faster.
    private func change(_ item: TeamTrash.Item, _ run: @escaping (UUID) async -> String?) {
        guard !working else { return }
        working = true
        Task {
            let problem = await run(item.id)
            await load()
            error = problem ?? error
            working = false
        }
    }
}

extension TeamTrash.Item {
    func matches(_ query: String, ticketKey: String) -> Bool {
        query.isEmpty || [task.fields.title, task.fields.description, "\(ticketKey)-\(task.ticketNumber)"].contains { $0.matchRange(of: query) != nil }
    }
}

private struct DeletedTaskRow: View {
    let item: TeamTrash.Item
    let ticketKey: String
    let restore: () -> Void
    let delete: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        let title = item.task.fields.title
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(Theme.font(.body, .medium)).foregroundStyle(theme.text)
                Text(["\(ticketKey)-\(item.task.ticketNumber)", item.task.fields.type.label, item.trashedAt.map { "Deleted " + $0.formatted(.dateTime.day().month(.abbreviated)) }]
                    .compactMap { $0 }.joined(separator: " · ")).font(Theme.font(.caption)).foregroundStyle(theme.muted).padding(.top, 2)
            }
            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                Button("Restore", action: restore).buttonStyle(.secondaryAction).help("Bring it back for everyone in the team").accessibilityLabel("Restore \(title)")
                Button(action: delete) {
                    GlyphIcon(.trash).foregroundStyle(theme.muted).iconButtonFrame().hoverHighlight(theme, cornerRadius: Theme.Radius.control)
                }.buttonStyle(.flat).help("Delete for good…").accessibilityLabel("Delete \(title) for good")
            }
        }
        .padding(.horizontal, 10).padding(.vertical, Theme.spaced(11))
        .hoverHighlight(theme, cornerRadius: Theme.Radius.control)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.lineSoft).frame(height: 1).padding(.horizontal, 10) }
        .contextMenu {
            Button("Restore", action: restore)
            Divider()
            Button("Delete for good…", role: .destructive, action: delete)
        }
        .accessibilityElement(children: .contain)
    }
}
#endif
