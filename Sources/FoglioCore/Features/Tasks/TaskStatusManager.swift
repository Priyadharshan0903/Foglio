import SwiftUI

struct TaskStatusManager: View {
    let store: Store
    let theme: Theme
    @Environment(\.dismiss) private var dismiss
    @State private var editingID: String?
    @State private var name = ""
    @State private var category: TaskWorkflow = .todo
    @State private var error: String?

    init(store: Store, theme: Theme, renaming status: TaskBoardStatus? = nil) {
        self.store = store; self.theme = theme
        _editingID = State(initialValue: status?.id); _name = State(initialValue: status?.name ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Workflow statuses").font(Theme.font(.title, .semibold))
                    Text("Name the steps your work moves through.").font(Theme.font(.label)).foregroundStyle(theme.muted)
                }
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(.flat).foregroundStyle(theme.accentDeep)
            }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(store.statuses.enumerated()), id: \.element.id) { index, status in
                        HStack(spacing: 12) {
                            LucideIcon(status.symbol).foregroundStyle(theme.accentDeep)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(status.name).font(Theme.font(.body, .medium))
                                Text(status.category.label + " category").font(Theme.font(.caption)).foregroundStyle(theme.muted)
                            }
                            Spacer()
                            Button { move(status, to: index - 1) } label: { LucideIcon(.arrowUp) }
                                .disabled(index == 0).help("Move status left")
                                .accessibilityLabel("Move \(status.name) left")
                            Button { move(status, to: index + 1) } label: { LucideIcon(.arrowDown) }
                                .disabled(index == store.statuses.count - 1).help("Move status right")
                                .accessibilityLabel("Move \(status.name) right")
                            Button("Rename") { editingID = status.id; name = status.name; error = nil }
                        }
                        .buttonStyle(.flat).font(Theme.font(.label)).padding(13)
                        .background(editingID == status.id ? theme.accentSoft : theme.surface)
                        .overlay(alignment: .bottom) { Rectangle().fill(theme.lineSoft).frame(height: 1) }
                    }
                }.clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card))
            }
            VStack(alignment: .leading, spacing: 12) {
                Text(editingID == nil ? "Add a status" : "Rename status").font(Theme.font(.body, .semibold))
                HStack(spacing: 12) {
                    TextField("Status name", text: $name).textFieldStyle(.plain)
                        .padding(10).background(theme.field).clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control))
                        .onSubmit(save)
                    if editingID == nil {
                        ThemedDropdown(title: "Category", theme: theme, value: category.label, symbol: category.symbol,
                                       field: true, options: TaskWorkflow.allCases.map { value in
                            DropdownOption(value.label, value.symbol, selected: value == category) { category = value }
                        }).frame(width: 142)
                    }
                    Button(editingID == nil ? "Add" : "Save", action: save).buttonStyle(.flat)
                        .foregroundStyle(theme.onAccent).padding(.horizontal, 14).padding(.vertical, 10)
                        .background(theme.accent).clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control))
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if editingID != nil {
                        Button("Cancel") { editingID = nil; name = ""; error = nil }.buttonStyle(.flat)
                    }
                }.font(Theme.font(.label))
                Text("Statuses in the Done category complete tasks. Renaming keeps every task in its current column.")
                    .font(Theme.font(.caption)).foregroundStyle(theme.muted)
                if let error { Text(error).font(Theme.font(.label)).foregroundStyle(theme.clay) }
            }
        }
        .padding(24).frame(width: 600, height: 620).foregroundStyle(theme.text)
        .background(theme.bg).tint(theme.accentDeep).preferredColorScheme(theme.isDark ? .dark : .light)
    }
    private func save() {
        do {
            store.clearPersistenceError()
            if let editingID { try store.updateStatus(id: editingID, name: name) }
            else { _ = try store.addStatus(name: name, category: category) }
            if let failure = store.persistenceError { error = "Could not save: " + failure; return }
            editingID = nil; name = ""; error = nil
        } catch { self.error = error.localizedDescription }
    }
    private func move(_ status: TaskBoardStatus, to index: Int) {
        do { try store.updateStatus(id: status.id, position: index) }
        catch { self.error = error.localizedDescription }
    }
}
