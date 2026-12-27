import SwiftUI

struct TaskStatusManager: View {
    let store: Store
    let theme: Theme
    let editing: StatusEditing
    @Environment(\.dismiss) private var dismiss
    @State private var editingID: String?
    @State private var name = ""
    @State private var category: TaskWorkflow = .todo
    @State private var color: String?
    @State private var working = false
    @State private var error: String?
    @State private var deleting: TaskBoardStatus?
    @FocusState private var naming: Bool

    init(store: Store, theme: Theme, editing: StatusEditing? = nil, renaming status: TaskBoardStatus? = nil) {
        self.store = store; self.theme = theme; self.editing = editing ?? .personal(store)
        _editingID = State(initialValue: status?.id); _name = State(initialValue: status?.name ?? ""); _color = State(initialValue: status?.color)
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
                Text(editingID == nil ? "Add a status" : editing.hasColors ? "Edit status" : "Rename status").font(Theme.font(.heading, .semibold)).accessibilityAddTraits(.isHeader)
                HStack(spacing: 8) {
                    TextField("Status name", text: $name).font(Theme.font(.body)).focused($naming).inputField(focused: naming).onSubmit(save)
                    if editing.hasColors { colorField }
                    if editingID == nil {
                        ThemedDropdown(title: "Category", theme: theme, value: category.label, symbol: category.symbol,
                                       field: true, options: editing.categories.map { value in
                            DropdownOption(value.label, value.symbol, selected: value == category) { category = value }
                        }).frame(width: Theme.scaled(142))
                    } else {
                        Button("Cancel") { stopEditing() }.buttonStyle(.secondaryAction)
                    }
                    Button(editingID == nil ? "Add" : "Save", action: save).buttonStyle(.primaryAction)
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || working)
                }
                Text((editing.categories.contains(.canceled) ? "Statuses in the Done category complete tasks, and those in Canceled close them." : "Statuses in the Done category complete tasks.")
                     + " The four built-in statuses can be renamed, but not deleted.")
                    .font(Theme.font(.label)).foregroundStyle(theme.muted).fixedSize(horizontal: false, vertical: true)
                if let error { NoticeBar(error) }
            }
        }
        .padding(24).frame(width: Theme.scaled(600), height: Theme.scaled(620)).foregroundStyle(theme.text).environment(\.theme, theme)
        .onAppear { if editingID != nil { naming = true } }
        .sheet(item: $deleting, onDismiss: stopRenamingDeleted) { TaskStatusDeletion(status: $0, store: store, theme: theme, editing: editing) }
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
            action(.pencil, "\(editing.hasColors ? "Edit" : "Rename") \(status.name)") { editingID = status.id; name = status.name; color = status.color; error = nil; naming = true }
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
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines), edited = store.statuses.first { $0.id == editingID }
        run {
            if let edited { await editing.edit(edited, name, color) } else { await editing.add(name, category, color) }
        } then: { stopEditing() }
    }
    private func stopEditing() { editingID = nil; name = ""; color = nil; error = nil }
    private func stopRenamingDeleted() {
        if let editingID, !store.statuses.contains(where: { $0.id == editingID }) { stopEditing() }
    }
    private func move(_ status: TaskBoardStatus, to index: Int) { run { await editing.move(status.id, index) } }

    /// One change at a time, because the next one depends on the list that comes back.
    private func run(_ change: @escaping () async -> String?, then finish: @escaping () -> Void = {}) {
        guard !working else { return }
        working = true
        Task {
            error = await change()
            working = false
            if error == nil { finish() }
        }
    }

    private var colorField: some View {
        let chosen = Mark.allCases.first { $0.code == color }
        return ThemedDropdown(title: "Color", theme: theme, value: color == nil ? "Auto color" : chosen?.name ?? "Custom",
                              image: color.map { Self.swatch($0) }, field: true, placeholder: color == nil,
                              options: [DropdownOption("Automatic", selected: color == nil) { color = nil }] + Mark.allCases.map { mark in
            DropdownOption(mark.name, image: Self.swatch(mark.code), selected: mark == chosen) { color = mark.code }
        }).frame(width: Theme.scaled(128))
    }
    private static func swatch(_ code: String) -> NSImage {
        let color = NSColor(TaskBoardStatus(id: "", name: "", category: .todo, color: code).vivid(.light))
        return NSImage(size: NSSize(width: 12, height: 12), flipped: false) { box in color.setFill(); NSBezierPath(ovalIn: box).fill(); return true }
    }
}
