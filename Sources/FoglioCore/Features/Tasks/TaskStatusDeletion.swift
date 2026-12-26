import SwiftUI

/// Asks where a status's tasks go before deleting it.
struct TaskStatusDeletion: View {
    let status: TaskBoardStatus
    let store: Store
    let theme: Theme
    let editing: StatusEditing
    @State private var destinationID: String
    @State private var error: String?
    @State private var working = false
    /// The server also counts tasks this Mac does not show, such as those in the trash.
    @State private var hasHiddenTasks = false
    @Environment(\.dismiss) private var dismiss

    init(status: TaskBoardStatus, store: Store, theme: Theme, editing: StatusEditing? = nil) {
        self.status = status; self.store = store; self.theme = theme; self.editing = editing ?? .personal(store)
        _destinationID = State(initialValue: Self.suggestion(for: status, in: store.statuses))
    }

    /// The built-in status of the same category keeps open tasks open. No built-in one is
    /// canceled, so canceled tasks go to another status of that kind if there is one.
    static func suggestion(for status: TaskBoardStatus, in statuses: [TaskBoardStatus]) -> String {
        let other = status.category == .canceled ? statuses.first { $0.category == .canceled && $0.id != status.id } : nil
        return other?.id ?? status.category.builtInID
    }

    private var count: Int { store.tasks.filter { store.status(for: $0).id == status.id }.count }
    private var asks: Bool { count > 0 || hasHiddenTasks }
    private var choices: [TaskBoardStatus] { store.statuses.filter { $0.id != status.id } }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Delete “\(status.name)”?").font(Theme.font(.title, .semibold))
                Text(!asks ? "It has no tasks." : "Choose a status for its \(count == 1 ? "task" : count == 0 ? "tasks" : "\(count) tasks").")
                    .font(Theme.font(.body)).foregroundStyle(theme.muted)
            }
            if asks, let destination = choices.first(where: { $0.id == destinationID }) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Move to").font(Theme.font(.label, .medium)).accessibilityHidden(true)
                    ThemedDropdown(title: "Move to", theme: theme, value: destination.name, symbol: destination.symbol, field: true,
                                   options: choices.map { choice in
                        DropdownOption(choice.name, choice.symbol, selected: choice.id == destinationID) { destinationID = choice.id }
                    })
                    if let effect = Self.effect(of: destination, from: status, one: count == 1) { Text(effect).font(Theme.font(.caption)).foregroundStyle(theme.muted) }
                }
            }
            if let error { NoticeBar(error) }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button("Cancel") { dismiss() }.buttonStyle(.secondaryAction).keyboardShortcut(.cancelAction)
                Button(asks ? "Move and delete" : "Delete status", action: delete).buttonStyle(.primaryAction).disabled(working)
            }
        }
        .padding(24).frame(width: Theme.scaled(400)).foregroundStyle(theme.text).environment(\.theme, theme)
        .sheetSurface(theme)
    }

    static func effect(of destination: TaskBoardStatus, from status: TaskBoardStatus, one: Bool) -> String? {
        guard destination.category != status.category else { return nil }
        let tasks = one ? "the task." : "the tasks."
        return switch destination.category {
        case .canceled: "This cancels " + tasks
        case .done: "This completes " + tasks
        default: status.category.isClosed ? "This reopens " + tasks : nil
        }
    }

    private func delete() {
        working = true
        Task {
            let refusal = await editing.delete(status, asks ? destinationID : nil)
            (error, working) = (refusal?.message, false)
            if refusal?.needsDestination == true { hasHiddenTasks = true }
            if refusal == nil { dismiss() }
        }
    }
}
