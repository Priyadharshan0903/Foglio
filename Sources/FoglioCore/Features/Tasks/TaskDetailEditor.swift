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
    let onOpen: (TaskItem) -> Void
    @Binding var closeOnOutsideClick: Bool
    let closeRequests: Int
    let onDraftChange: (Bool) -> Void
    @State private var name: String
    @State private var details: String
    @State private var statusID: String
    @State private var lane: Lane
    @State private var priority: TaskPriority
    @State private var type: TaskType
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
    /// A related task to open once this one is saved or discarded.
    @State private var next: TaskItem?
    @State private var newSubtask = ""
    @State private var datePickerPresented = false
    @FocusState private var nameFocused: Bool
    @FocusState private var cardFocused: Bool

    init(task: TaskItem, isNew: Bool, store: Store, theme: Theme,
         closeOnOutsideClick: Binding<Bool> = .constant(true), closeRequests: Int = 0,
         onDraftChange: @escaping (Bool) -> Void = { _ in },
         onClose: @escaping () -> Void, onOpen: @escaping (TaskItem) -> Void = { _ in }, onDelete: @escaping () -> Void) {
        self.task = task; self.isNew = isNew; self.store = store; self.theme = theme
        self.onClose = onClose; self.onDelete = onDelete; self.onOpen = onOpen
        self.closeRequests = closeRequests; self.onDraftChange = onDraftChange
        _closeOnOutsideClick = closeOnOutsideClick
        _name = State(initialValue: task.label); _details = State(initialValue: task.meta)
        _statusID = State(initialValue: store.status(for: task).id); _lane = State(initialValue: task.lane)
        _priority = State(initialValue: task.taskPriority); _type = State(initialValue: task.taskType)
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
            && labelValues.allSatisfy { $0.utf8.count <= 80 } && subtaskTitle.count <= 400
    }
    private var validationHint: String {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Enter a title to create the task." }
        if name.count > 400 { return "Keep the title within 400 characters." }
        if project.count > 120 || assignee.count > 120 { return "Project and assignee can each have 120 characters." }
        if subtaskTitle.count > 400 { return "Keep the subtask within 400 characters." }
        return "Use up to 20 labels of 80 bytes each."
    }
    private var subtaskTitle: String { newSubtask.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Stories and bugs can be split up. A half-typed subtask keeps its field,
    /// so changing the type cannot hide it.
    private var takesSubtasks: Bool { !isNew && (type != .task || !newSubtask.isEmpty) }
    private var hasChanges: Bool {
        name != task.label || details != task.meta || statusID != store.status(for: task).id || lane != task.lane
            || type != task.taskType || priority != task.taskPriority || project != (task.project ?? "") || assignee != (task.assignee ?? "")
            || labelValues != (task.labels ?? []) || hasDueDate != (task.dueDate != nil)
            || (hasDueDate && dueDate != task.dueDate) || estimate != (task.estimate ?? 0) || parentID != task.parentID || blockedBy != Set(task.blockedBy ?? [])
            || !subtaskTitle.isEmpty
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    TextField("Task title", text: $name, axis: .vertical)
                        .textFieldStyle(.plain).font(Theme.font(.title, .semibold)).foregroundStyle(theme.text)
                        .lineLimit(1...4).focused($nameFocused).padding(.horizontal, 28).padding(.top, 22).padding(.bottom, 14)
                    RichTextEditor(id: task.id, markdown: $details, controller: controller, theme: theme, baseURL: store.root,
                                   placeholder: "Add a description…", accessibilityName: "Task description")
                    subtasks
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                properties.frame(width: Theme.scaled(296)).frame(maxHeight: .infinity, alignment: .top)
                    .overlay(alignment: .leading) { Rectangle().fill(theme.line).frame(width: 1) }
            }
            footer
        }
        // The panel behind is glass. The page colour keeps long text readable.
        .background(theme.page.opacity(Glass.available ? 0.8 : 1)).tint(theme.accentDeep)
        .environment(\.quietFields, true)
        .focusable().focused($cardFocused).focusEffectDisabled().defaultFocus($cardFocused, !isNew)
        .onChange(of: closeRequests) { _, _ in if !confirmingClose && !datePickerPresented { requestClose() } }
        .onChange(of: hasChanges, initial: true) { _, changed in onDraftChange(changed) }
        .onAppear { store.editingTaskIds.insert(task.id) }
        .onDisappear { store.editingTaskIds.remove(task.id) }
        .onExitCommand(perform: requestClose).task {
            if isNew { nameFocused = true } else { cardFocused = true }
        }
        .alert(isNew ? "Save this new task?" : "Save changes to this task?", isPresented: $confirmingClose) {
            Button(isNew ? "Create task" : "Save changes", action: save).disabled(!valid)
            Button("Discard changes", role: .destructive, action: finish)
            Button("Keep editing", role: .cancel) { next = nil }
        } message: { Text("You have unsaved changes. Save them or keep editing.") }
    }
    private var header: some View {
        HStack(spacing: 10) {
            if !project.isEmpty { ProjectMark(name: project, store: store); Text(project).lineLimit(1) } else { Text(lane.label).lineLimit(1) }
            GlyphIcon(.chevronRight, .small).accessibilityHidden(true)
            TypeMark(type: type)
            if isNew { Text("New \(type.rawValue)").foregroundStyle(theme.text) }
            else {
                Button {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(task.ticketID, forType: .string)
                } label: {
                    HStack(spacing: 6) {
                        Text(task.ticketID).monospacedDigit().foregroundStyle(theme.text)
                        GlyphIcon(.copy, .small)
                    }.padding(.horizontal, 6).frame(height: Theme.Size.control).hoverHighlight(theme, cornerRadius: Theme.Radius.small)
                }.buttonStyle(.flat).help("Copy ticket ID").accessibilityLabel("Copy ticket ID \(task.ticketID)")
            }
            Spacer()
            ThemedDropdown(title: "Task editor options", theme: theme, symbol: .ellipsis, options: [
                DropdownOption("Close on outside click", selected: closeOnOutsideClick) { closeOnOutsideClick.toggle() }
            ])
            Button(action: requestClose) {
                GlyphIcon(.x).foregroundStyle(theme.muted)
                    .iconButtonFrame().hoverHighlight(theme, cornerRadius: Theme.Radius.small)
            }.buttonStyle(.flat).help("Close").accessibilityLabel("Close task editor")
        }.font(Theme.font(.label)).foregroundStyle(theme.muted).padding(.leading, 28).padding(.trailing, 12).frame(height: Theme.Size.bar)
            .overlay(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1) }
    }
    private var properties: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                heading("Properties")
                let status = store.statuses.first { $0.id == statusID } ?? store.status(for: task)
                property("Type") {
                    ThemedDropdown(title: "Type", theme: theme, value: type.label, image: type.image, field: true,
                                   options: TaskType.allCases.map { value in
                        DropdownOption(value.label, image: value.image, selected: value == type) { type = value }
                    })
                }
                property("Status") {
                    ThemedDropdown(title: "Status", theme: theme, value: status.name, image: status.image(theme),
                                   field: true, options: store.statuses.map { item in
                        DropdownOption(item.name, image: item.image(theme), selected: item.id == statusID) { statusID = item.id }
                    })
                }
                property("Priority") {
                    ThemedDropdown(title: "Priority", theme: theme, value: priority.label, image: priority.image(theme),
                                   field: true, placeholder: priority == .none, options: TaskPriority.allCases.map { value in
                        DropdownOption(value.label, image: value.image(theme), selected: value == priority) { priority = value }
                    })
                }
                property("List") {
                    ThemedDropdown(title: "List", theme: theme, value: lane.label, symbol: .list,
                                   field: true, options: store.lanes.map { list in
                        DropdownOption(list.label, .list, selected: list == lane) { lane = list }
                    })
                }
                property("Assignee") {
                    suggestions("Assignee", symbol: .user, placeholder: "Unassigned", selection: $assignee,
                                values: store.tasks.compactMap(\.assignee))
                }
                property("Project") {
                    suggestions("Project", symbol: .layers, placeholder: "No project", selection: $project,
                                values: store.tasks.compactMap(\.project)) { ProjectMark.image($0, store: store) }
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
                    ThemedDropdown(title: "Estimate", theme: theme, value: points(estimate), symbol: .chart,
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
                        .font(Theme.font(.caption)).foregroundStyle(theme.muted).padding(.top, 10)
                }
            }.padding(.horizontal, 16).padding(.vertical, 18)
        }
    }
    private func points(_ n: Int) -> String {
        n == 0 ? "No estimate" : (n == 1 ? "1 point" : "\(n) points")
    }

    private func suggestions(_ title: String, symbol: Glyph, placeholder: String, selection: Binding<String>,
                             values: [String], image: @escaping (String) -> NSImage? = { _ in nil }) -> some View {
        let all = Set(values + [selection.wrappedValue]).filter { !$0.isEmpty }.sorted()
        let empty = selection.wrappedValue.isEmpty
        return ThemedDropdown(title: title, theme: theme, value: empty ? placeholder : selection.wrappedValue, symbol: symbol,
                              image: empty ? nil : image(selection.wrappedValue), field: true, placeholder: empty, search: "Find or enter \(title.lowercased())",
                              add: { selection.wrappedValue = $0 }, options: [
            DropdownOption(placeholder, .minus, selected: empty) { selection.wrappedValue = "" }
        ] + all.map { name in
            DropdownOption(name, symbol, image: image(name), selected: selection.wrappedValue == name) { selection.wrappedValue = name }
        })
    }

    private var labelPicker: some View {
        let choices = Set(store.tasks.flatMap { $0.labels ?? [] } + labelValues).sorted()
        return ThemedDropdown(title: "Labels", theme: theme, value: labelValues.isEmpty ? "Add labels" : labelValues.joined(separator: ", "),
                              symbol: .tag, field: true, placeholder: labelValues.isEmpty, search: "Find or add labels",
                              add: { labels = (labelValues + [$0]).joined(separator: ", ") }, multiple: true,
                              options: choices.map { name in
            let selected = labelValues.contains(name)
            return DropdownOption(name, .tag, selected: selected) {
                labels = (selected ? labelValues.filter { $0 != name } : labelValues + [name]).joined(separator: ", ")
            }
        })
    }

    @ViewBuilder private var relationships: some View {
        let others = store.tasks.filter { $0.id != task.id }
        let parent = others.first { $0.id == parentID }
        // Offers stories and bugs, and keeps any other parent that is already set.
        let parents = others.filter { $0.taskType != .task || $0.id == parentID }
        property("Parent") {
            ThemedDropdown(title: "Parent", theme: theme, value: parent.map(taskName) ?? "No parent", symbol: .cornerUpLeft,
                           image: parent?.taskType.image, field: true, placeholder: parent == nil, search: "Find a story or bug", options: [
                DropdownOption("No parent", .minus, selected: parentID == nil) { parentID = nil }
            ] + parents.map { item in
                DropdownOption(taskName(item), image: item.taskType.image, selected: parentID == item.id) { parentID = item.id }
            })
        }
        property("Blocked by") {
            ThemedDropdown(title: "Blocked by", theme: theme, value: blockedBy.isEmpty ? "No blockers" : "\(blockedBy.count) selected",
                           symbol: .link, field: true, placeholder: blockedBy.isEmpty, search: "Find by title or ID",
                           multiple: true, options: [DropdownOption("Clear blockers", .minus, enabled: !blockedBy.isEmpty) {
                blockedBy.removeAll()
            }] + others.map { item in
                DropdownOption(taskName(item), selected: blockedBy.contains(item.id)) {
                    if !blockedBy.insert(item.id).inserted { blockedBy.remove(item.id) }
                }
            })
        }
        relatedTasks(others.filter { blockedBy.contains($0.id) })
    }
    /// Subtasks saved under a plain task stay visible.
    @ViewBuilder private var subtasks: some View {
        let children = store.manuallyOrderedTasks.filter { $0.parentID == task.id }
        if !children.isEmpty || takesSubtasks {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("Subtasks").font(Theme.font(.label, .medium)).foregroundStyle(theme.text).accessibilityAddTraits(.isHeader)
                    if !children.isEmpty {
                        Text("\(children.filter(\.done).count) of \(children.count) done").font(Theme.font(.label)).foregroundStyle(theme.muted)
                    }
                }.padding(.horizontal, 8).padding(.bottom, 4)
                ScrollView {
                    VStack(spacing: 0) { ForEach(children) { subtask($0) } }
                }.frame(height: CGFloat(min(5, children.count)) * Theme.Size.row)
                if takesSubtasks {
                    HStack(spacing: 2) {
                        GlyphIcon(.plus).foregroundStyle(theme.muted).iconButtonFrame()
                        TextField("Add a subtask", text: $newSubtask).textFieldStyle(.plain).font(Theme.font(.body))
                            .foregroundStyle(theme.text).onSubmit { addSubtask() }
                    }.frame(height: Theme.Size.row)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
        }
    }
    private func subtask(_ child: TaskItem) -> some View {
        HStack(spacing: 2) {
            Button { store.setDone(taskId: child.id, done: !child.done) } label: {
                StatusMark(status: store.status(for: child)).iconButtonFrame()
            }.buttonStyle(.flat).help(child.done ? "Mark as not done" : "Mark as done")
                .accessibilityLabel("Mark \(child.label) as \(child.done ? "not done" : "done")")
            Button { leave(for: child) } label: {
                HStack(spacing: 10) {
                    Text(child.ticketID).font(Theme.font(.label)).monospacedDigit().foregroundStyle(theme.muted)
                    Text(child.label).font(Theme.font(.body)).strikethrough(child.done).lineLimit(1)
                        .foregroundStyle(child.done ? theme.muted : theme.text)
                    Spacer(minLength: 8)
                    if let name = child.assignee, !name.isEmpty { AssigneeMark(name: name) }
                }.frame(height: Theme.Size.row).padding(.trailing, 8)
            }.buttonStyle(.flat).help("Open " + taskName(child))
        }.hoverHighlight(theme, cornerRadius: Theme.Radius.small)
    }
    private func taskName(_ item: TaskItem) -> String { item.ticketID + " · " + item.label }
    private func related(_ item: TaskItem) -> some View {
        Button { leave(for: item) } label: {
            Text(item.label).font(Theme.font(.label)).strikethrough(item.done).foregroundStyle(item.done ? theme.muted : theme.text)
                .lineLimit(1).frame(maxWidth: .infinity, minHeight: Theme.Size.control, alignment: .leading)
        }.buttonStyle(.flat).help("Open " + taskName(item))
    }
    private func relatedTasks(_ items: [TaskItem]) -> some View {
        ForEach(items) { item in
            HStack(spacing: 2) { StatusMark(status: store.status(for: item)).iconButtonFrame(); related(item) }
                .hoverHighlight(theme, cornerRadius: Theme.Radius.small)
        }
    }
    private func heading(_ title: String) -> some View {
        Text(title).font(Theme.font(.label, .medium)).foregroundStyle(theme.muted)
            .accessibilityAddTraits(.isHeader).padding(.bottom, 6)
    }
    private func property<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 6) {
            Text(title).font(Theme.font(.label)).foregroundStyle(theme.muted).frame(width: Theme.scaled(78), alignment: .leading)
            content()
        }
    }
    private var footer: some View {
        HStack(spacing: 12) {
            if !isNew {
                Button(action: onDelete) {
                    GlyphIcon(.trash).foregroundStyle(theme.clay).iconButtonFrame().hoverHighlight(theme)
                }.buttonStyle(.flat).help("Delete task").accessibilityLabel("Delete task")
            }
            if let saveError { Text(saveError).font(Theme.font(.caption)).foregroundStyle(theme.clay).lineLimit(2) }
            else if !valid { Text(validationHint).font(Theme.font(.caption)).foregroundStyle(theme.muted) }
            Spacer()
            Button("Cancel", action: requestClose).buttonStyle(.secondaryAction)
            Button(isNew ? "Create task" : "Save changes", action: save).buttonStyle(.primaryAction).disabled(!valid)
                .keyboardShortcut(.return, modifiers: [.command, .shift]).help("Save (⇧⌘Return)")
        }.padding(.leading, 20).padding(.trailing, 12).frame(height: Theme.Size.bar)
            .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
    }
    private func requestClose() { leave(for: nil) }
    private func leave(for related: TaskItem?) {
        next = related
        if hasChanges { confirmingClose = true } else { finish() }
    }
    private func finish() {
        if let next { onOpen(store.tasks.first { $0.id == next.id } ?? next) } else { onClose() }
    }
    /// Returns false when a typed subtask could not be saved.
    @discardableResult private func addSubtask() -> Bool {
        guard !subtaskTitle.isEmpty else { return true }
        guard subtaskTitle.count <= 400 else { return false }
        saveError = store.failure {
            store.addTask(TaskItem(label: subtaskTitle, lane: task.lane, project: project.nilIfEmpty, parentID: task.id))
        }
        if saveError == nil { newSubtask = "" }
        return saveError == nil
    }
    private func save() {
        guard valid else { nameFocused = true; return }
        var updated = store.tasks.first { $0.id == task.id } ?? task
        updated.label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.meta = details.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.lane = store.lanes.contains(lane) ? lane : store.defaultLane
        updated.priority = priority
        updated.setType(type)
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
        guard addSubtask() else { return }
        finish()
    }
}

private extension String { var nilIfEmpty: String? { isEmpty ? nil : self } }
