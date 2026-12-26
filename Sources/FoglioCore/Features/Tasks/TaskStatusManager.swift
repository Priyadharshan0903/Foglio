import SwiftUI

struct TaskStatusManager: View {
    let store: Store
    let theme: Theme
    @Environment(\.dismiss) private var dismiss
    @State private var editingID: String?
    @State private var name = ""
    @State private var category: TaskWorkflow = .todo
    @State private var error: String?
    @State private var deleting: TaskBoardStatus?
    @FocusState private var naming: Bool

    init(store: Store, theme: Theme, renaming status: TaskBoardStatus? = nil) {
        self.store = store; self.theme = theme
        _editingID = State(initialValue: status?.id); _name = State(initialValue: status?.name ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Workflow statuses").font(Theme.font(.title, .medium)).accessibilityAddTraits(.isHeader)
                    Text("Name the steps your work moves through.").font(Theme.font(.body)).foregroundStyle(theme.muted)
                }
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(.secondaryAction).keyboardShortcut(.cancelAction)
            }
            ScrollView {
                VStack(spacing: 0) { ForEach(Array(store.statuses.enumerated()), id: \.element.id) { row($1, at: $0) } }
                    .background(theme.card).clipShape(shape).overlay { shape.strokeBorder(theme.line).allowsHitTesting(false) }
                    .motion(value: store.statuses.map(\.id))
            }
            VStack(alignment: .leading, spacing: 10) {
                Text(editingID == nil ? "Add a status" : "Rename status").font(Theme.font(.heading, .semibold)).accessibilityAddTraits(.isHeader)
                HStack(spacing: 8) {
                    TextField("Status name", text: $name).font(Theme.font(.body)).focused($naming).inputField(focused: naming).onSubmit(save)
                    if editingID == nil {
                        ThemedDropdown(title: "Category", theme: theme, value: category.label, symbol: category.symbol,
                                       field: true, options: TaskWorkflow.personal.map { value in
                            DropdownOption(value.label, value.symbol, selected: value == category) { category = value }
                        }).frame(width: Theme.scaled(142))
                    } else {
                        Button("Cancel") { editingID = nil; name = ""; error = nil }.buttonStyle(.secondaryAction)
                    }
                    Button(editingID == nil ? "Add" : "Save", action: save).buttonStyle(.primaryAction)
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Text("Statuses in the Done category complete tasks. The four built-in statuses can be renamed, but not deleted.")
                    .font(Theme.font(.label)).foregroundStyle(theme.muted).fixedSize(horizontal: false, vertical: true)
                if let error { NoticeBar(error) }
            }
        }
        .padding(24).frame(width: Theme.scaled(600), height: Theme.scaled(620)).foregroundStyle(theme.text).environment(\.theme, theme)
        .onAppear { if editingID != nil { naming = true } }
        .sheet(item: $deleting, onDismiss: stopRenamingDeleted) { TaskStatusDeletion(status: $0, store: store, theme: theme) }
        .sheetSurface(theme)
    }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous) }

    private func row(_ status: TaskBoardStatus, at index: Int) -> some View {
        HStack(spacing: 4) {
            StatusMark(status: status).padding(.trailing, 8)
            VStack(alignment: .leading, spacing: 3) {
                Text(status.name).font(Theme.font(.body, .medium))
                Text(status.category.label + " category").font(Theme.font(.label)).foregroundStyle(theme.muted)
            }
            Spacer(minLength: 8)
            action(.arrowUp, "Move \(status.name) left", enabled: index > 0) { move(status, to: index - 1) }
            action(.arrowDown, "Move \(status.name) right", enabled: index < store.statuses.count - 1) { move(status, to: index + 1) }
            action(.pencil, "Rename \(status.name)") { editingID = status.id; name = status.name; error = nil; naming = true }
            action(.trash, status.isBuiltIn ? "Built-in statuses can’t be deleted" : "Delete \(status.name)", enabled: !status.isBuiltIn) { deleting = status }
        }
        .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, Theme.spaced(9))
        .background(editingID == status.id ? theme.accentSoft : .clear)
        .overlay(alignment: .top) { if index > 0 { Rectangle().fill(theme.lineSoft).frame(height: 1) } }
    }

    private func action(_ icon: Glyph, _ label: String, enabled: Bool = true, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            GlyphIcon(icon).foregroundStyle(theme.muted).iconButtonFrame().hoverHighlight(theme, cornerRadius: Theme.Radius.control, active: enabled)
        }.buttonStyle(.flat).disabled(!enabled).opacity(enabled ? 1 : 0.35).help(label).accessibilityLabel(label)
    }

    private func save() {
        error = store.failure {
            if let editingID { try store.updateStatus(id: editingID, name: name) }
            else { _ = try store.addStatus(name: name, category: category) }
        }
        if error == nil { editingID = nil; name = "" }
    }
    private func stopRenamingDeleted() {
        if let editingID, !store.statuses.contains(where: { $0.id == editingID }) { self.editingID = nil; name = ""; error = nil }
    }
    private func move(_ status: TaskBoardStatus, to index: Int) {
        error = store.failure { try store.updateStatus(id: status.id, position: index) }
    }
}
