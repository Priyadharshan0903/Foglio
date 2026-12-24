import SwiftUI
import AppKit

/// Room for the document and its properties without putting metadata in prose.
struct TaskDetailEditor: View {
    let task: TaskItem
    let isNew: Bool
    let store: Store
    let theme: Theme
    let onClose: () -> Void
    let onDelete: () -> Void
    @Binding var closeOnOutsideClick: Bool
    @State private var name: String
    @State private var details: String
    @State private var statusID: String
    @State private var lane: Lane
    @State private var priority: TaskPriority
    @State private var project: String
    @State private var assignee: String
    @State private var labels: String
    @State private var hasDueDate: Bool
    @State private var dueDate: Date
    @State private var parentID: UUID?
    @State private var blockedBy: Set<UUID>
    @State private var estimate: Int
    @State private var saveError: String?
    @State private var controller = NoteEditorController()
    @State private var confirmingClose = false
    @State private var datePickerPresented = false
    @FocusState private var nameFocused: Bool
    @FocusState private var cardFocused: Bool

    init(task: TaskItem, isNew: Bool, store: Store, theme: Theme,
         closeOnOutsideClick: Binding<Bool> = .constant(true),
         onClose: @escaping () -> Void, onDelete: @escaping () -> Void) {
        self.task = task; self.isNew = isNew; self.store = store; self.theme = theme
        self.onClose = onClose; self.onDelete = onDelete
        _closeOnOutsideClick = closeOnOutsideClick
        _name = State(initialValue: task.label); _details = State(initialValue: task.meta)
        _statusID = State(initialValue: store.status(for: task).id); _lane = State(initialValue: task.lane)
        _priority = State(initialValue: task.taskPriority)
        _project = State(initialValue: task.project ?? ""); _assignee = State(initialValue: task.assignee ?? "")
        _labels = State(initialValue: (task.labels ?? []).joined(separator: ", "))
        _hasDueDate = State(initialValue: task.dueDate != nil)
        _dueDate = State(initialValue: task.dueDate ?? Calendar.current.startOfDay(for: Clock.now()))
        _estimate = State(initialValue: task.estimate ?? 0)
        _parentID = State(initialValue: task.parentID)
        _blockedBy = State(initialValue: Set(task.blockedBy ?? []))
    }
    private var labelValues: [String] {
        var seen = Set<String>()
        return labels.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }
    private var valid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && name.count <= 400
            && project.count <= 120 && assignee.count <= 120 && labelValues.count <= 20
            && labelValues.allSatisfy { $0.utf8.count <= 80 }
    }
    private var validationHint: String {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Enter a title to create the task." }
        if name.count > 400 { return "Keep the title within 400 characters." }
        if project.count > 120 || assignee.count > 120 { return "Project and assignee can each have 120 characters." }
        return "Use up to 20 labels of 80 bytes each."
    }
    private var hasChanges: Bool {
        name != task.label || details != task.meta || statusID != store.status(for: task).id || lane != task.lane
            || priority != task.taskPriority || project != (task.project ?? "") || assignee != (task.assignee ?? "")
            || labelValues != (task.labels ?? []) || hasDueDate != (task.dueDate != nil)
            || (hasDueDate && dueDate != task.dueDate) || estimate != (task.estimate ?? 0) || parentID != task.parentID || blockedBy != Set(task.blockedBy ?? [])
    }
    private var size: CGSize {
        let screen = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1280, height: 1000)
        return CGSize(width: min(1000, max(740, screen.width - 100)), height: min(684, max(540, screen.height - 100)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    TextField("Task title", text: $name, axis: .vertical)
                        .textFieldStyle(.plain).font(Typo.sans(23, .semibold)).foregroundStyle(theme.text)
                        .lineLimit(1...4).focused($nameFocused).padding(.horizontal, 28).padding(.vertical, 20)
                    RichTextEditor(id: task.id, markdown: $details, controller: controller, theme: theme, baseURL: store.root,
                                   placeholder: "Add a description…", accessibilityName: "Task description")
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                properties.frame(width: 308).frame(maxHeight: .infinity, alignment: .top)
                    .background(theme.bg.opacity(0.72))
                    .overlay(alignment: .leading) { Rectangle().fill(theme.line).frame(width: 1) }
            }
            footer
        }
        .frame(width: size.width, height: size.height).background(theme.surface).tint(theme.accentDeep)
        .focusable().focused($cardFocused).focusEffectDisabled().defaultFocus($cardFocused, !isNew)
        .background {
            TaskOutsideClickMonitor(enabled: closeOnOutsideClick && !confirmingClose && !datePickerPresented, onOutside: requestClose)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
        .interactiveDismissDisabled()
        .onAppear { store.editingTaskIds.insert(task.id) }
        .onDisappear { store.editingTaskIds.remove(task.id) }
        .preferredColorScheme(theme.isDark ? .dark : .light)
        .onExitCommand(perform: requestClose).task {
            if isNew { nameFocused = true } else { cardFocused = true }
        }
        .alert(isNew ? "Save this new task?" : "Save changes to this task?", isPresented: $confirmingClose) {
            Button(isNew ? "Create task" : "Save changes", action: save).disabled(!valid)
            Button("Discard changes", role: .destructive, action: onClose)
            Button("Keep editing", role: .cancel) {}
        } message: { Text("You have unsaved changes. Save them or keep editing.") }
    }
    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "square.stack").foregroundStyle(theme.muted)
            Text(lane.label).font(Typo.sans(12)).foregroundStyle(theme.muted)
            Text("/").foregroundStyle(theme.muted)
            if isNew { Text("New task").font(Typo.sans(12)).foregroundStyle(theme.muted) }
            else {
                Button {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(task.ticketID, forType: .string)
                } label: {
                    Label(task.ticketID, systemImage: "doc.on.doc").font(Typo.mono(12)).foregroundStyle(theme.accentDeep)
                }.buttonStyle(.flat).help("Copy ticket ID")
            }
            Spacer()
            ThemedDropdown(title: "Task editor options", theme: theme, symbol: "ellipsis", options: [
                DropdownOption("Close on outside click", selected: closeOnOutsideClick) { closeOnOutsideClick.toggle() }
            ])
            Button(action: requestClose) {
                Image(systemName: "xmark").font(.system(size: 11)).foregroundStyle(theme.muted)
                    .frame(width: 28, height: 28).hoverHighlight(theme, cornerRadius: 5)
            }.buttonStyle(.flat).help("Close").accessibilityLabel("Close task editor")
        }.padding(.horizontal, 24).padding(.vertical, 12)
            .overlay(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1) }
    }
    private var properties: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 7) {
                heading("Properties")
                let status = store.statuses.first { $0.id == statusID } ?? store.status(for: task)
                property("Status") {
                    ThemedDropdown(title: "Status", theme: theme, value: status.name, symbol: status.symbol,
                                   field: true, options: store.statuses.map { item in
                        DropdownOption(item.name, item.symbol, selected: item.id == statusID) { statusID = item.id }
                    })
                }
                property("Priority") {
                    ThemedDropdown(title: "Priority", theme: theme, value: priority.label, symbol: priority.symbol,
                                   field: true, placeholder: priority == .none, options: TaskPriority.allCases.map { value in
                        DropdownOption(value.label, value.symbol, selected: value == priority) { priority = value }
                    })
                }
                property("List") {
                    ThemedDropdown(title: "List", theme: theme, value: lane.label, symbol: "list.bullet",
                                   field: true, search: store.lanes.count > 7 ? "Find list" : nil, options: store.lanes.map { list in
                        DropdownOption(list.label, "list.bullet", selected: list == lane) { lane = list }
                    })
                }
                property("Assignee") {
                    suggestions("Assignee", symbol: "person", placeholder: "Unassigned", selection: $assignee,
                                values: store.tasks.compactMap(\.assignee))
                }
                property("Project") {
                    suggestions("Project", symbol: "square.stack", placeholder: "No project", selection: $project,
                                values: store.tasks.compactMap(\.project))
                }
                property("Labels") { labelPicker }
                property("Due date") {
                    ThemedDatePicker(selection: Binding(
                        get: { hasDueDate ? dueDate : nil },
                        set: { value in
                            hasDueDate = value != nil
                            if let value { dueDate = value }
                        }), isPresented: $datePickerPresented, theme: theme)
                }
                property("Estimate") {
                    ThemedDropdown(title: "Estimate", theme: theme, value: points(estimate), symbol: "chart.bar",
                                   field: true, placeholder: estimate == 0, search: "Find points (0–100)",
                                   options: (0...100).map { value in
                        DropdownOption(points(value), selected: estimate == value) { estimate = value }
                    })
                }
                Divider().overlay(theme.line).padding(.vertical, 8)
                heading("Relationships")
                relationships
                if !isNew {
                    Text("Created " + task.createdAt.formatted(date: .abbreviated, time: .omitted))
                        .font(Typo.sans(11)).foregroundStyle(theme.muted).padding(.top, 10)
                }
            }.padding(18)
        }
    }
    private func points(_ n: Int) -> String {
        n == 0 ? "No estimate" : (n == 1 ? "1 point" : "\(n) points")
    }

    private func suggestions(_ title: String, symbol: String, placeholder: String, selection: Binding<String>,
                             values: [String]) -> some View {
        let all = Set(values + [selection.wrappedValue]).filter { !$0.isEmpty }.sorted()
        let empty = selection.wrappedValue.isEmpty
        return ThemedDropdown(title: title, theme: theme, value: empty ? placeholder : selection.wrappedValue, symbol: symbol,
                              field: true, placeholder: empty, search: "Find or enter \(title.lowercased())",
                              add: { selection.wrappedValue = $0 }, options: [
            DropdownOption(placeholder, "minus", selected: empty) { selection.wrappedValue = "" }
        ] + all.map { name in
            DropdownOption(name, symbol, selected: selection.wrappedValue == name) { selection.wrappedValue = name }
        })
    }

    private var labelPicker: some View {
        let choices = Set(store.tasks.flatMap { $0.labels ?? [] } + labelValues).sorted()
        return ThemedDropdown(title: "Labels", theme: theme, value: labelValues.isEmpty ? "Add labels" : labelValues.joined(separator: ", "),
                              symbol: "tag", field: true, placeholder: labelValues.isEmpty, search: "Find or add labels",
                              add: { labels = (labelValues + [$0]).joined(separator: ", ") }, multiple: true,
                              options: choices.map { name in
            let selected = labelValues.contains(name)
            return DropdownOption(name, "tag", selected: selected) {
                labels = (selected ? labelValues.filter { $0 != name } : labelValues + [name]).joined(separator: ", ")
            }
        })
    }

    @ViewBuilder private var relationships: some View {
        let others = store.tasks.filter { $0.id != task.id }
        let parent = others.first { $0.id == parentID }
        property("Parent task") {
            ThemedDropdown(title: "Parent task", theme: theme, value: parent.map(taskName) ?? "No parent", symbol: "arrow.turn.up.left",
                           field: true, placeholder: parent == nil, search: "Find by title or ID", options: [
                DropdownOption("No parent", "minus", selected: parentID == nil) { parentID = nil }
            ] + others.map { item in
                DropdownOption(taskName(item), selected: parentID == item.id) { parentID = item.id }
            })
        }
        property("Blocked by") {
            ThemedDropdown(title: "Blocked by", theme: theme, value: blockedBy.isEmpty ? "No blockers" : "\(blockedBy.count) selected",
                           symbol: "link", field: true, placeholder: blockedBy.isEmpty, search: "Find by title or ID",
                           multiple: true, options: [DropdownOption("Clear blockers", "minus", enabled: !blockedBy.isEmpty) {
                blockedBy.removeAll()
            }] + others.map { item in
                DropdownOption(taskName(item), selected: blockedBy.contains(item.id)) {
                    if !blockedBy.insert(item.id).inserted { blockedBy.remove(item.id) }
                }
            })
        }
        let children = others.filter { $0.parentID == task.id }
        relatedTasks(others.filter { blockedBy.contains($0.id) })
        if !children.isEmpty {
            heading("Subtasks · \(children.filter(\.done).count)/\(children.count)").padding(.top, 6)
            relatedTasks(children)
        }
    }
    private func taskName(_ item: TaskItem) -> String { item.ticketID + " · " + item.label }
    private func relatedTasks(_ items: [TaskItem]) -> some View {
        ForEach(items) { item in
            Label(taskName(item), systemImage: item.done ? "checkmark.circle" : "circle")
                .font(Typo.sans(11.5)).foregroundStyle(theme.muted).lineLimit(2)
        }
    }
    private func heading(_ title: String) -> some View {
        Text(title).font(Typo.sans(13, .semibold)).foregroundStyle(theme.text)
            .accessibilityAddTraits(.isHeader).padding(.bottom, 5)
    }
    private func property<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 10) {
            Text(title).font(Typo.sans(12)).foregroundStyle(theme.muted).frame(width: 76, alignment: .leading)
            content()
        }
    }
    private var footer: some View {
        HStack(spacing: 12) {
            if !isNew {
                Button(action: onDelete) {
                    Image(systemName: "trash").foregroundStyle(theme.clay).frame(width: 28, height: 28).hoverHighlight(theme)
                }.buttonStyle(.flat).help("Delete task").accessibilityLabel("Delete task")
            }
            if let saveError { Text(saveError).font(Typo.sans(11)).foregroundStyle(theme.clay).lineLimit(2) }
            else if !valid { Text(validationHint).font(Typo.sans(11)).foregroundStyle(theme.muted) }
            Spacer()
            Button("Cancel", action: requestClose).buttonStyle(.flat).font(Typo.sans(12)).foregroundStyle(theme.muted)
                .padding(.horizontal, 10).frame(height: 32).hoverHighlight(theme)
            Text("⇧⌘↩").font(Typo.sans(11)).foregroundStyle(theme.muted).accessibilityHidden(true)
            Button(isNew ? "Create task" : "Save changes", action: save)
                .buttonStyle(.flat).font(Typo.sans(12, .semibold)).foregroundStyle(valid ? theme.onAccent : theme.muted)
                .padding(.horizontal, 14).frame(height: 32).background(valid ? theme.accent : theme.field)
                .clipShape(RoundedRectangle(cornerRadius: 7)).disabled(!valid)
                .keyboardShortcut(.return, modifiers: [.command, .shift]).help("Save (⌘⇧Return)")
        }.padding(16).overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
    }
    private func requestClose() {
        if hasChanges { confirmingClose = true } else { onClose() }
    }
    private func save() {
        guard valid else { nameFocused = true; return }
        var updated = store.tasks.first { $0.id == task.id } ?? task
        updated.label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.meta = details.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.lane = store.lanes.contains(lane) ? lane : store.defaultLane
        updated.priority = priority
        updated.project = project.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        updated.assignee = assignee.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        updated.labels = labelValues; updated.dueDate = hasDueDate ? dueDate : nil
        updated.estimate = estimate == 0 ? nil : estimate
        updated.parentID = parentID
        updated.blockedBy = blockedBy.sorted { $0.uuidString < $1.uuidString }
        do { try TaskRelations.validate(updated, among: store.tasks) }
        catch { saveError = error.localizedDescription; return }
        if isNew && !store.tasks.contains(where: { $0.id == task.id }) { updated.done = false; updated.completedAt = nil }
        store.clearPersistenceError()
        if isNew && !store.tasks.contains(where: { $0.id == task.id }) { store.addTask(updated) }
        else { store.update(updated) }
        store.setStatus(taskId: task.id, statusID: statusID)
        if let error = store.persistenceError { saveError = "Could not save: " + error; return }
        onClose()
    }
}

private extension String { var nilIfEmpty: String? { isEmpty ? nil : self } }
