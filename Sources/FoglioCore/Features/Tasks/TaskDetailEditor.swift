import SwiftUI
import AppKit

/// The task itself on the left, and its properties in a column on the right.
struct TaskDetailEditor: View {
    let task: TaskItem
    let isNew: Bool
    let store: Store
    let theme: Theme
    let onClose: () -> Void
    let onDelete: () -> Void
    let onOpen: (TaskItem) -> Void
    @Binding var placement: TaskPlacement
    @Binding var closeOnOutsideClick: Bool
    let closeRequests: Int
    let switchRequests: Int
    let switchTo: TaskItem?
    let onDraftChange: (Bool) -> Void
    @State private var name: String
    @State private var details: String
    @State private var statusID: String
    /// The column shown when the editor opened. Only choosing another one moves the task.
    @State private var originalStatusID: String
    @State private var lane: Lane
    @State private var priority: TaskPriority
    @State private var kind: TaskKind
    @State private var project: String
    @State private var assignee: Assignee
    @State private var labels: String
    @State private var cycleID: UUID?
    @State private var hasDueDate: Bool
    @State private var dueDate: Date
    @State private var parentID: UUID?
    @State private var links: TaskLinks
    @State private var linking = false
    @State private var attachments: [TaskAttachment]
    /// Copied into the library by this draft, whether or not it still uses them.
    @State private var addedFiles: [TaskAttachment] = []
    @State private var dropping = false
    /// The links from when the editor opened. Kept in state, because `init` runs
    /// again on redraw and would mistake a link added since for one removed here.
    @State private var originalLinks: TaskLinks
    #if FOGLIO_DEV
    @Environment(WorkspaceSession.self) private var workspaces: WorkspaceSession?
    #endif
    @State private var estimate: Int
    @State private var saveError: String?
    @State private var controller = NoteEditorController()
    @State private var confirmingClose = false
    /// A related task to open once this one is saved or discarded.
    @State private var next: TaskItem?
    @State private var newItem = ""
    @State private var newItemKind = TaskKind.subtask
    @State private var titleEdit: SubItemEdit?
    @State private var datePickerPresented = false
    @FocusState private var nameFocused: Bool
    @FocusState private var newItemFocused: Bool
    @FocusState private var cardFocused: Bool
    @State private var width: CGFloat?

    init(task: TaskItem, isNew: Bool, store: Store, theme: Theme,
         placement: Binding<TaskPlacement> = .constant(.dialog),
         closeOnOutsideClick: Binding<Bool> = .constant(true), closeRequests: Int = 0,
         switchRequests: Int = 0, switchTo: TaskItem? = nil,
         onDraftChange: @escaping (Bool) -> Void = { _ in },
         onClose: @escaping () -> Void, onOpen: @escaping (TaskItem) -> Void = { _ in }, onDelete: @escaping () -> Void) {
        self.task = task; self.isNew = isNew; self.store = store; self.theme = theme
        self.onClose = onClose; self.onDelete = onDelete; self.onOpen = onOpen
        self.closeRequests = closeRequests; self.onDraftChange = onDraftChange
        self.switchRequests = switchRequests; self.switchTo = switchTo
        _closeOnOutsideClick = closeOnOutsideClick; _placement = placement
        _name = State(initialValue: task.label); _details = State(initialValue: task.meta)
        let shownStatusID = store.status(for: task).id
        _statusID = State(initialValue: shownStatusID); _originalStatusID = State(initialValue: shownStatusID); _lane = State(initialValue: task.lane)
        _priority = State(initialValue: task.taskPriority); _kind = State(initialValue: task.kind)
        _project = State(initialValue: task.project ?? ""); _assignee = State(initialValue: task.assignedTo)
        _cycleID = State(initialValue: task.cycleID)
        _labels = State(initialValue: (task.labels ?? []).joined(separator: ", "))
        _hasDueDate = State(initialValue: task.dueDate != nil)
        _dueDate = State(initialValue: task.dueDate ?? Calendar.current.startOfDay(for: Clock.now()))
        _estimate = State(initialValue: task.estimate ?? 0)
        _parentID = State(initialValue: task.parentID)
        let startLinks = TaskLinks(of: task, among: store.tasks)
        _originalLinks = State(initialValue: startLinks)
        _links = State(initialValue: startLinks)
        _attachments = State(initialValue: task.attachments ?? [])
    }
    private var labelValues: [String] {
        var seen = Set<String>()
        return labels.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }
    private var valid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && name.count <= 400
            && project.count <= 120 && typedAssignee.count <= 120 && labelValues.count <= 20
            && labelValues.allSatisfy { $0.utf8.count <= 80 } && newItemTitle.count <= 400
            && (titleEdit?.title.count ?? 0) <= 400 && (!kind.isSubItem || parentID != nil)
    }
    private var validationHint: String {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Enter a title to create the task." }
        if name.count > 400 { return "Keep the title within 400 characters." }
        if project.count > 120 || typedAssignee.count > 120 { return "Project and assignee can each have 120 characters." }
        if newItemTitle.count > 400 || (titleEdit?.title.count ?? 0) > 400 { return "Keep each sub-item within 400 characters." }
        if kind.isSubItem && parentID == nil { return "Choose the story this belongs to." }
        return "Use up to 20 labels of 80 bytes each."
    }
    private var typedAssignee: String { if case .name(let name) = assignee { name } else { "" } }
    private var newItemTitle: String { newItem.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// A type changed to story has to be saved before it can be split up.
    private var takesSubItems: Bool { !isNew && kind == .story && task.takesSubItems }
    private var children: [TaskItem] { store.manuallyOrderedTasks.filter { $0.parentID == task.id } }
    private var titleChanged: Bool {
        titleEdit.map { edit in store.tasks.contains { $0.id == edit.id && $0.label != edit.title } } ?? false
    }
    /// From the outermost task to this one's parent.
    private var ancestors: [TaskItem] {
        var chain: [TaskItem] = [], next = kind.isSubItem ? parentID : nil
        while let id = next, let parent = store.tasks.first(where: { $0.id == id }), !chain.contains(where: { $0.id == id }) {
            chain.insert(parent, at: 0); next = parent.parentID
        }
        return chain
    }
    private var hasChanges: Bool {
        name != task.label || details != task.meta || statusID != originalStatusID || lane != task.lane
            || kind != task.kind || priority != task.taskPriority || project != (task.project ?? "") || assignee != task.assignedTo
            || labelValues != (task.labels ?? []) || cycleID != task.cycleID || hasDueDate != (task.dueDate != nil)
            || (hasDueDate && dueDate != task.dueDate) || estimate != (task.estimate ?? 0) || parentID != task.parentID || links != originalLinks
            || attachments != (task.attachments ?? []) || !newItemTitle.isEmpty || titleChanged
    }
    /// A narrow editor, such as the side panel, lists the properties below the
    /// title instead of in a column beside it.
    private var stacked: Bool { (width ?? .infinity) < Theme.scaled(720) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            HStack(spacing: 0) {
                page
                if !stacked { properties.frame(width: Theme.scaled(292)) }
            }
            footer
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .tint(theme.accentDeep)
        .environment(\.quietFields, true)
        .focusable().focused($cardFocused).focusEffectDisabled().defaultFocus($cardFocused, !isNew)
        .onChange(of: closeRequests) { _, _ in if !confirmingClose && !datePickerPresented { requestClose() } }
        .onChange(of: switchRequests) { _, _ in
            if let switchTo, !confirmingClose && !datePickerPresented { leave(for: switchTo) }
        }
        .onChange(of: hasChanges, initial: true) { _, changed in onDraftChange(changed) }
        .onAppear { store.editingTaskIds.insert(task.id) }
        .onDisappear {
            store.editingTaskIds.remove(task.id)
            // A deleted task can still be brought back, so its own files stay.
            let saved = store.tasks.contains { $0.id == task.id }
            store.removeUnusedAttachments(addedFiles + (saved ? task.attachments ?? [] : []))
        }
        .onExitCommand(perform: requestClose).task {
            if isNew { nameFocused = true } else { cardFocused = true }
        }
        .alert(isNew ? "Save this new task?" : "Save changes to this task?", isPresented: $confirmingClose) {
            Button(isNew ? "Create task" : "Save changes", action: save).disabled(!valid)
            Button("Discard changes", role: .destructive) { titleEdit = nil; finish() }
            Button("Keep editing", role: .cancel) { next = nil }
        } message: { Text("You have unsaved changes. Save them or keep editing.") }
    }
    private var header: some View {
        HStack(spacing: 10) {
            if isNew {
                Text("New " + kind.label.lowercased()).font(Theme.font(.title, .medium)).foregroundStyle(theme.text).accessibilityAddTraits(.isHeader)
                Spacer()
                options
                closeButton
            } else {
                closeButton
                Rectangle().fill(theme.line).frame(width: 1, height: Theme.scaled(16))
                if !project.isEmpty { ProjectMark(name: project, store: store); Text(project).lineLimit(1) } else { Text(lane.label).lineLimit(1) }
                GlyphIcon(.chevronRight, .small).accessibilityHidden(true)
                ForEach(ancestors) { parent in
                    Button { leave(for: parent) } label: {
                        HStack(spacing: 6) {
                            TypeMark(kind: parent.kind)
                            Text(parent.ticketID).monospacedDigit().foregroundStyle(theme.accentDeep).fixedSize()
                            Text(parent.label)
                        }.lineLimit(1).padding(.horizontal, 6).frame(height: Theme.Size.control).hoverHighlight(theme, cornerRadius: Theme.Radius.small)
                    }.buttonStyle(.flat).padding(.horizontal, -6).help("Open " + taskName(parent)).accessibilityLabel("Open parent " + taskName(parent)).layoutPriority(-1)
                    GlyphIcon(.chevronRight, .small).accessibilityHidden(true)
                }
                TypeMark(kind: kind)
                Button {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(task.ticketID, forType: .string)
                } label: {
                    HStack(spacing: 6) {
                        Text(task.ticketID).monospacedDigit().foregroundStyle(theme.text)
                        GlyphIcon(.copy, .small)
                    }.padding(.horizontal, 6).frame(height: Theme.Size.control).hoverHighlight(theme, cornerRadius: Theme.Radius.small)
                }.buttonStyle(.flat).help("Copy ticket ID").accessibilityLabel("Copy ticket ID \(task.ticketID)")
                Spacer()
                options
            }
        }.font(Theme.font(.label)).foregroundStyle(theme.muted)
            .padding(.leading, isNew ? margin : 14).padding(.trailing, 14).frame(height: Theme.Size.bar + 4)
            .overlay(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1) }
    }
    private var margin: CGFloat { 24 }
    private var options: some View {
        ThemedDropdown(title: "Task editor options", theme: theme, symbol: .ellipsis, options: TaskPlacement.allCases.map { place in
            DropdownOption("Open in " + place.label.lowercased(), selected: placement == place) { placement = place }
        } + [.divider] + [
            DropdownOption("Close on outside click", selected: closeOnOutsideClick) { closeOnOutsideClick.toggle() }
        ])
    }
    private var closeButton: some View {
        Button(action: requestClose) {
            GlyphIcon(.x).foregroundStyle(theme.muted)
                .iconButtonFrame().hoverHighlight(theme, cornerRadius: Theme.Radius.small)
        }.buttonStyle(.flat).help("Close").accessibilityLabel("Close task editor")
    }

    /// Fills the panel, and scrolls when the window is too short for it.
    private var page: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    TextField("Task title", text: $name, axis: .vertical).textFieldStyle(.plain)
                        .font(Theme.font(.title, .medium)).foregroundStyle(theme.text)
                        .lineLimit(1...4).focused($nameFocused)
                        .padding(.horizontal, margin).padding(.top, 20)
                    actions.padding(.horizontal, margin).padding(.top, 12).padding(.bottom, 14)
                    if stacked {
                        propertyRows.padding(.horizontal, margin).padding(.bottom, 14)
                            .overlay(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1) }
                    }
                    description.padding(.horizontal, margin).padding(.top, 4).padding(.bottom, 8)
                    #if FOGLIO_DEV
                    if let workspaces, workspaces.activeTeam != nil, workspaces.store === store, !isNew {
                        section { DevelopmentSection(taskID: task.id, store: store, session: workspaces) }
                    }
                    #endif
                    subItems(wide: geometry.size.width >= Theme.scaled(660))
                    if !attachments.isEmpty {
                        section {
                            TaskAttachmentList(attachments: attachments, store: store, onAdd: chooseFiles,
                                               onRemove: { file in Motion.perform { attachments.removeAll { $0 == file } } }, onError: { saveError = $0 })
                        }
                    }
                    if linking || !links.isEmpty {
                        section {
                            LinkedItems(taskID: task.id, store: store, links: $links, adding: $linking, onOpen: { leave(for: $0) }, onError: { saveError = $0 })
                        }
                    }
                    #if FOGLIO_DEV
                    if let workspaces, workspaces.activeTeam != nil, workspaces.store === store, !isNew, task.ticketNumber != nil {
                        if let comments = workspaces.comments {
                            section { CommentsSection(taskID: task.id, store: store, session: workspaces, comments: comments) }
                        }
                        section { HistorySection(taskID: task.id, session: workspaces) }
                    }
                    #endif
                }.frame(width: geometry.size.width, alignment: .leading).frame(minHeight: geometry.size.height, alignment: .top)
            }
            // Files dropped on the description itself are placed in its text.
            .dropDestination(for: URL.self) { files, _ in
                let files = files.filter(\.isFileURL)
                guard !files.isEmpty else { return false }
                attach(files)
                return true
            } isTargeted: { dropping = $0 }
            .overlay { if dropping { Rectangle().strokeBorder(theme.accent, lineWidth: 2).allowsHitTesting(false) } }
        }
    }

    /// A raised box that grows with the text, so the page scrolls rather
    /// than the description. Long text stays folded until Show more.
    private var description: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        return RichTextEditor(id: task.id, markdown: $details, controller: controller, theme: theme, baseURL: store.root,
                              placeholder: "Add a description…", accessibilityName: "Task description", inset: 16,
                              collapsedHeight: Theme.scaled(220), ground: theme.raised)
            .background(theme.raised, in: shape)
            .overlay { shape.strokeBorder(theme.line, lineWidth: 1).allowsHitTesting(false) }
            .shadow(color: Appearance.current.shadows ? .black.opacity(theme.isDark ? 0.28 : 0.06) : .clear, radius: 6, y: 2)
    }

    private var properties: some View {
        ScrollView {
            propertyRows.padding(.leading, 20).padding(.trailing, 12).padding(.vertical, 14)
        }
        .frame(maxHeight: .infinity).background(theme.isDark ? theme.field.opacity(0.6) : theme.track)
        .overlay(alignment: .leading) { Rectangle().fill(theme.line).frame(width: 1) }
    }

    private var propertyRows: some View {
        VStack(alignment: .leading, spacing: 2) {
            property("Status") { statusField }
            property("Priority") { priorityField }
            property("Assignee") { assigneeField }
            property("Due date") { dueField }
            divider
            property("Type") { typeField }
            if kind.isSubItem { property("Parent") { parentField } }
            property("Project") { projectField }
            property("Labels") { labelPicker }
            if cycleID != nil || !store.plan.cycles.isEmpty { property("Cycle") { cycleField } }
            property("List") { listField }
            property("Estimate") { estimateField }
            if !isNew {
                divider
                fact("Created", task.createdAt)
                if let details = store.taskDetails[task.id] {
                    if let id = details.createdBy { fact("Created by", store.people.first { $0.id == id }?.label ?? "Former member") }
                    if let date = details.startedAt { fact("Started", date) }
                    if let date = details.canceledAt { fact("Canceled", date) }
                }
            }
        }
    }

    private func fact(_ title: String, _ date: Date) -> some View { fact(title, date.formatted(.dateTime.day().month(.abbreviated).year())) }
    private func fact(_ title: String, _ value: String) -> some View {
        property(title) {
            Text(value).font(Theme.font(.label)).foregroundStyle(theme.muted).padding(.leading, 8).lineLimit(1).help(value)
        }
    }

    private var divider: some View {
        Rectangle().fill(theme.line).frame(height: 1).padding(.trailing, 8).padding(.vertical, stacked ? 6 : 10)
    }

    /// Only a story can keep sub-items, saved or half-typed.
    private var typeField: some View {
        let split = !children.isEmpty || !newItemTitle.isEmpty
        return ThemedDropdown(title: "Type", theme: theme, value: kind.label, image: kind.image, field: true, options: TaskKind.allCases.map { value in
            let enabled = !split || value == .story || value == kind
            return DropdownOption(value.label, image: value.image, selected: value == kind, enabled: enabled, hint: enabled ? nil : "Has sub-items") { kind = value }
        })
    }
    private var statusField: some View {
        let status = store.statuses.first { $0.id == statusID } ?? store.status(for: task)
        return ThemedDropdown(title: "Status", theme: theme, value: status.name, image: status.image(theme),
                              field: true, options: store.statuses.map { item in
            DropdownOption(item.name, image: item.image(theme), selected: item.id == statusID) { statusID = item.id }
        })
    }
    private var priorityField: some View {
        let empty = priority == .none
        return ThemedDropdown(title: "Priority", theme: theme, value: priority.label, image: priority.image(theme), field: true,
                              placeholder: empty, options: TaskPriority.allCases.map { value in
            DropdownOption(value.label, image: value.image(theme), selected: value == priority) { priority = value }
        })
    }
    private var listField: some View {
        ThemedDropdown(title: "List", theme: theme, value: lane.label, field: true, options: store.lanes.map { list in
            DropdownOption(list.label, .list, selected: list == lane) { lane = list }
        })
    }
    @ViewBuilder private var assigneeField: some View {
        if store.choosesPeople {
            PersonField(store: store, selection: $assignee)
            #if FOGLIO_DEV
                .task { await workspaces?.loadPeople() }
            #endif
        } else {
            suggestions("Assignee", symbol: .user, placeholder: "Unassigned", selection: Binding { typedAssignee } set: { assignee = Assignee(name: $0) },
                        values: store.tasks.compactMap(\.assignee))
        }
    }
    private var projectField: some View {
        suggestions("Project", symbol: .layers, placeholder: "No project", selection: $project,
                    values: store.tasks.compactMap(\.project) + store.plan.projects.filter { !$0.status.isClosed }.map(\.name)) { ProjectMark.image($0, store: store) }
    }
    private var dueField: some View {
        ThemedDatePicker(selection: Binding(
            get: { hasDueDate ? dueDate : nil },
            set: { value in
                hasDueDate = value != nil
                if let value { dueDate = value }
            }), isPresented: $datePickerPresented, theme: theme)
    }
    private var estimateField: some View {
        ThemedDropdown(title: "Estimate", theme: theme, value: points(estimate),
                       field: true, placeholder: estimate == 0, search: "Find points (0–100)", options: (0...100).map { value in
            DropdownOption(points(value), selected: estimate == value) { estimate = value }
        })
    }
    private func points(_ n: Int) -> String {
        n == 0 ? "No estimate" : (n == 1 ? "1 point" : "\(n) points")
    }

    private func suggestions(_ title: String, symbol: Glyph, placeholder: String, selection: Binding<String>,
                             values: [String], image: @escaping (String) -> NSImage? = { _ in nil }) -> some View {
        let all = Set(values + [selection.wrappedValue]).filter { !$0.isEmpty }.sorted()
        let empty = selection.wrappedValue.isEmpty
        return ThemedDropdown(title: title, theme: theme, value: empty ? placeholder : selection.wrappedValue,
                              image: empty ? nil : image(selection.wrappedValue), field: true, placeholder: empty, search: "Find or enter \(title.lowercased())",
                              add: { selection.wrappedValue = $0 }, options: [
            DropdownOption(placeholder, .minus, selected: empty) { selection.wrappedValue = "" }
        ] + all.map { name in
            DropdownOption(name, symbol, image: image(name), selected: selection.wrappedValue == name) { selection.wrappedValue = name }
        })
    }

    private var labelPicker: some View {
        let choices = Set(store.tasks.flatMap { $0.labels ?? [] } + store.plan.labels.map(\.name) + labelValues).sorted()
        return ThemedDropdown(title: "Labels", theme: theme, value: labelValues.isEmpty ? "Add labels" : labelValues.joined(separator: ", "),
                              field: true, placeholder: labelValues.isEmpty, search: "Find or add labels",
                              add: { labels = (labelValues + [store.plan.label(named: $0)?.name ?? $0]).joined(separator: ", ") }, multiple: true,
                              options: choices.map { name in
            let selected = labelValues.contains(name)
            return DropdownOption(name, .tag, image: store.isTeam ? MarkColorField.swatch(store.plan.color(ofLabel: name, theme)) : nil, selected: selected) {
                labels = (selected ? labelValues.filter { $0 != name } : labelValues + [name]).joined(separator: ", ")
            }
        })
    }

    private var cycleField: some View {
        let chosen = store.plan.cycles.first { $0.id == cycleID }
        return ThemedDropdown(title: "Cycle", theme: theme, value: chosen?.label ?? (cycleID == nil ? "No cycle" : "Deleted cycle"), field: true, placeholder: chosen == nil,
                              search: "Find a cycle", options: [DropdownOption("No cycle", .minus, selected: cycleID == nil) { cycleID = nil }] + store.plan.cycles.reversed().map { cycle in
            DropdownOption(cycle.label, .calendar, selected: cycle.id == cycleID, hint: cycle.phase() == .running ? "Now" : cycle.dates) { cycleID = cycle.id }
        })
    }

    private var parentField: some View {
        let others = store.tasks.filter { $0.id != task.id }
        let parent = others.first { $0.id == parentID }
        // Keeps a parent from an older library, even if it could not be chosen now.
        let parents = others.filter { $0.takesSubItems || $0.id == parentID }
        return ThemedDropdown(title: "Parent", theme: theme, value: parent.map(taskName) ?? "Choose a parent",
                              image: parent?.kind.image, field: true, placeholder: parent == nil, search: "Find a story",
                              options: parents.map { item in
            DropdownOption(taskName(item), image: item.kind.image, selected: parentID == item.id) { parentID = item.id }
        })
    }
    /// Shortcuts to the sections below, which stay hidden until they are used.
    private var actions: some View {
        HStack(spacing: 8) {
            action("Attach", .paperclip, perform: chooseFiles)
            if takesSubItems { action("Add sub-item", .listChecks) { newItemFocused = true } }
            action("Link item", .link) { Motion.perform { linking = true } }
        }
    }
    private func action(_ title: String, _ symbol: Glyph, perform: @escaping () -> Void) -> some View {
        Button(action: perform) { Label(title, icon: symbol) }.buttonStyle(.secondaryAction)
    }
    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false; panel.allowsMultipleSelection = true
        panel.message = "Add files to this item."; panel.prompt = "Attach"
        panel.present { attach(panel.urls) }
    }
    private func attach(_ files: [URL]) {
        do {
            let copies = try store.copyAttachments(files)
            addedFiles += copies; saveError = nil
            Motion.perform { attachments += copies }
        } catch { saveError = error.localizedDescription }
    }
    private func section<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content().frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, margin).padding(.vertical, 18)
            .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
    }
    /// Sub-items saved under a plain task stay visible.
    @ViewBuilder private func subItems(wide: Bool) -> some View {
        let children = children
        if !children.isEmpty || takesSubItems {
            section { VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 7) {
                    Text("Sub-items").font(Theme.font(.heading, .medium)).foregroundStyle(theme.text).accessibilityAddTraits(.isHeader)
                    if !children.isEmpty {
                        let done = children.filter(\.done).count
                        ProgressRing(value: Double(done) / Double(children.count)).padding(.leading, 3)
                        Text("\(done)/\(children.count)").font(Theme.font(.label)).monospacedDigit().foregroundStyle(theme.muted)
                            .accessibilityLabel("\(done) of \(children.count) done")
                    }
                }
                if !children.isEmpty {
                    SubItemTable(items: children, store: store, showsAssignee: wide, edit: $titleEdit, onCommit: { if !confirmingClose { commitTitle() } },
                                 onOpen: { leave(for: $0) }, onError: { saveError = $0 })
                }
                if takesSubItems {
                    HStack(spacing: 4) {
                        ThemedDropdown(title: "Type of the new sub-item", theme: theme, value: newItemKind.label, image: newItemKind.image,
                                       options: TaskKind.choices(subItems: true).map { value in
                            DropdownOption(value.label, image: value.image, selected: value == newItemKind) { newItemKind = value }
                        })
                        Rectangle().fill(theme.line).frame(width: 1, height: Theme.scaled(16)).padding(.trailing, 6)
                        TextField("Add a \(newItemKind.label.lowercased())", text: $newItem).textFieldStyle(.plain).font(Theme.font(.body))
                            .foregroundStyle(theme.text).focused($newItemFocused).onSubmit { addSubItem() }
                        if !newItemTitle.isEmpty { Button("Add") { addSubItem() }.buttonStyle(.secondaryAction) }
                    }.padding(.horizontal, 5).frame(height: Theme.Size.listRow)
                        .overlay { RoundedRectangle(cornerRadius: Theme.Radius.control).strokeBorder(theme.line) }
                }
            } }
        }
    }
    private func taskName(_ item: TaskItem) -> String { item.ticketID + " · " + item.label }
    private func property<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 6) {
            Text(title).font(Theme.font(.label)).foregroundStyle(theme.muted)
                .frame(width: Theme.scaled(76), alignment: .leading)
            content()
            Spacer(minLength: 0)
        }.frame(maxWidth: .infinity).frame(height: stacked ? Theme.Size.control : Theme.Size.row)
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
        }.padding(.horizontal, 14).frame(height: Theme.Size.bar + 8)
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
    /// Returns false when a typed sub-item could not be saved.
    @discardableResult private func addSubItem() -> Bool {
        guard !newItemTitle.isEmpty else { return true }
        guard newItemTitle.count <= 400 else { return false }
        saveError = store.failure {
            store.addTask(TaskItem(label: newItemTitle, lane: task.lane, project: project.nilIfEmpty, parentID: task.id, type: newItemKind.type))
        }
        if saveError == nil { newItem = "" }
        return saveError == nil
    }
    /// Saves a sub-item's new title. An empty one keeps the old title.
    @discardableResult private func commitTitle() -> Bool {
        guard let edit = titleEdit else { return true }
        let title = edit.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if titleChanged, !title.isEmpty, var item = store.tasks.first(where: { $0.id == edit.id }) {
            guard title.count <= 400 else { return false }
            item.label = title
            saveError = store.failure { store.update(item) }
            guard saveError == nil else { return false }
        }
        titleEdit = nil
        return true
    }
    private func save() {
        guard valid else { nameFocused = true; return }
        var updated = store.tasks.first { $0.id == task.id } ?? task
        updated.label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.meta = details.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.lane = store.lanes.contains(lane) ? lane : store.defaultLane
        updated.priority = priority
        updated.setType(kind.type)
        updated.project = project.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        if assignee != task.assignedTo {
            store.assign(store.choosesPeople ? assignee : Assignee(name: typedAssignee.trimmingCharacters(in: .whitespacesAndNewlines)), to: &updated)
        }
        if cycleID != task.cycleID { updated.cycleID = cycleID }
        updated.labels = labelValues; updated.dueDate = hasDueDate ? dueDate : nil
        updated.estimate = estimate == 0 ? nil : estimate
        if kind.isSubItem || kind != task.kind { updated.parentID = kind.isSubItem ? parentID : nil }
        updated.attachments = attachments.isEmpty ? nil : attachments
        var linked: [TaskItem] = []
        do {
            if kind != task.kind || parentID != task.parentID { try TaskRelations.validateParent(of: updated, among: store.tasks) }
            try TaskRelations.validate(updated, among: store.tasks)
            if links != originalLinks {
                let current = TaskLinks(of: store.tasks.first { $0.id == task.id } ?? task, among: store.tasks)
                linked = try links.rebased(from: originalLinks, onto: current).apply(to: &updated, among: store.tasks)
            }
        }
        catch { saveError = error.localizedDescription; return }
        if isNew && !store.tasks.contains(where: { $0.id == task.id }) { updated.done = false; updated.completedAt = nil }
        store.clearPersistenceError()
        if isNew && !store.tasks.contains(where: { $0.id == task.id }) { store.addTask(updated); store.update(linked) }
        else { store.update([updated] + linked) }
        if isNew || statusID != originalStatusID { store.setStatus(taskId: task.id, statusID: statusID) }
        if let error = store.persistenceError { saveError = "Could not save: " + error; return }
        guard addSubItem(), commitTitle() else { return }
        finish()
    }
}

private extension String { var nilIfEmpty: String? { isEmpty ? nil : self } }
