import SwiftUI

/// Asks where a status's tasks go before deleting it.
struct TaskStatusDeletion: View {
    let status: TaskBoardStatus
    let store: Store
    let theme: Theme
    @State private var destinationID: String
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    /// Suggests the built-in status of the same category, which keeps open tasks open.
    init(status: TaskBoardStatus, store: Store, theme: Theme) {
        self.status = status; self.store = store; self.theme = theme
        _destinationID = State(initialValue: TaskBoardStatus.starters.first { $0.category == status.category }!.id)
    }

    private var count: Int { store.tasks.filter { store.status(for: $0).id == status.id }.count }
    private var choices: [TaskBoardStatus] { store.statuses.filter { $0.id != status.id } }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Delete “\(status.name)”?").font(Theme.font(.title, .semibold))
                Text(count == 0 ? "It has no tasks." : "Choose a status for its \(count == 1 ? "task" : "\(count) tasks").")
                    .font(Theme.font(.body)).foregroundStyle(theme.muted)
            }
            if count > 0, let destination = choices.first(where: { $0.id == destinationID }) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Move to").font(Theme.font(.label, .medium)).accessibilityHidden(true)
                    ThemedDropdown(title: "Move to", theme: theme, value: destination.name, symbol: destination.symbol, field: true,
                                   options: choices.map { choice in
                        DropdownOption(choice.name, choice.symbol, selected: choice.id == destinationID) { destinationID = choice.id }
                    })
                    if let effect = effect(of: destination) { Text(effect).font(Theme.font(.caption)).foregroundStyle(theme.muted) }
                }
            }
            if let error { Text(error).font(Theme.font(.label)).foregroundStyle(theme.clay) }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button("Cancel") { dismiss() }.buttonStyle(.secondaryAction).keyboardShortcut(.cancelAction)
                Button(count == 0 ? "Delete status" : "Move and delete", action: delete).buttonStyle(.primaryAction)
            }
        }
        .padding(24).frame(width: Theme.scaled(400)).foregroundStyle(theme.text).environment(\.theme, theme)
        .background(theme.bg).tint(theme.accentDeep).preferredColorScheme(theme.isDark ? .dark : .light)
    }

    private func effect(of destination: TaskBoardStatus) -> String? {
        let one = count == 1
        switch (status.category == .done, destination.category == .done) {
        case (false, true): return one ? "This completes the task." : "This completes the tasks."
        case (true, false): return one ? "This reopens the task." : "This reopens the tasks."
        default: return nil
        }
    }

    private func delete() {
        error = store.failure { try store.deleteStatus(id: status.id, movingTasksTo: destinationID) }
        if error == nil { dismiss() }
    }
}
