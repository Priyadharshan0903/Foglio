import SwiftUI

struct TasksView: View {
    @Bindable var state: AppState
    let store: Store
    @State private var status: TaskStatus = .all
    @State private var filter = TaskFilter()
    @State private var laneEdit: LaneEdit?
    @FocusState private var laneFieldFocused: Bool
    @State private var pendingLaneDeletion: Lane?
    @State private var draggedTaskID: UUID?
    @State private var completingTaskIDs: Set<UUID> = []
    @State private var collapsedStatuses: Set<String> = []
    @State private var managingStatuses = false
    @State private var renamingStatus: TaskBoardStatus?
    @State private var deletingStatus: TaskBoardStatus?
    @State private var moveError: String?
    @State private var sort: TaskSort = .manual
    private var access = StatusEditingAccess()
    #if FOGLIO_DEV
    @Environment(WorkspaceSession.self) private var workspaces: WorkspaceSession?
    @State private var editedProject: TeamProject?
    #endif
    private var projects: [String] { Array(Set(store.tasks.compactMap(\.project).filter { !$0.isEmpty })).sorted() }
    private var theme: Theme { state.theme }
    private var selectedList: Lane? {
        get { filter.list }
        nonmutating set { filter.list = newValue }
    }
    /// The page's tasks before filtering.
    private var pageTasks: [TaskItem] { store.manuallyOrderedTasks.filter { state.taskProject == nil || $0.project == state.taskProject } }
    private var scopedTasks: [TaskItem] { pageTasks.filter(filter.matches) }
    private var visible: [TaskItem] {
        sort.ordered(TaskListQuery.filtered(scopedTasks, status: status, list: nil, search: state.search, preservingOrder: sort == .manual))
    }

    init(state: AppState, store: Store) { self.state = state; self.store = store }

    var body: some View {
        Group {
            switch state.taskLayout {
            case .board: board.transition(.opacity)
            case .list: list.transition(.opacity)
            case .timeline: TaskTimeline(tasks: visible, state: state, store: store, onOpen: { state.openTask($0) }).transition(.opacity)
            }
        }
        .motion(Motion.fade, value: state.taskLayout)
        .pageBar(theme) {
            VStack(alignment: .leading, spacing: 0) {
                header
                filterChips
                if laneEdit != nil { listNameField.padding(.horizontal, Theme.Size.gutter).padding(.top, 12) }
            }.padding(.bottom, 12)
        }
        .motion(Motion.fade, value: activeFilters.map(\.label))
        .background(theme.page).tint(theme.accentDeep).environment(\.theme, theme)
        // Track completion above the status groups: a moved card gets a new
        // SwiftUI identity in its destination column (in both layouts).
        .onChange(of: Set(store.tasks.filter(\.done).map(\.id))) { previous, current in
            completingTaskIDs.formUnion(current.subtracting(previous))
            completingTaskIDs.formIntersection(current)
        }
        .task(id: completingTaskIDs) {
            guard !completingTaskIDs.isEmpty else { return }
            do { try await Task.sleep(for: .milliseconds(600)) }
            catch { return }
            completingTaskIDs.removeAll()
        }
        .onChange(of: pageTasks) { _, tasks in filter.prune(to: tasks, cycles: store.plan.cycles) }
        .onChange(of: store.plan.cycles) { _, cycles in filter.prune(to: pageTasks, cycles: cycles) }
        .onChange(of: store.lanes) { _, lanes in
            if let selectedList, !lanes.contains(selectedList) { self.selectedList = nil }
        }
        .sheet(isPresented: $managingStatuses) { TaskStatusManager(store: store, theme: theme, editing: access.editing(store)) }
        .sheet(item: $renamingStatus) { TaskStatusManager(store: store, theme: theme, editing: access.editing(store), renaming: $0) }
        #if FOGLIO_DEV
        .sheet(item: $editedProject) { project in if let workspaces { TeamProjectForm(session: workspaces, theme: theme, project: project) } }
        #endif
        .sheet(item: $deletingStatus) { TaskStatusDeletion(status: $0, store: store, theme: theme, editing: access.editing(store)) }
        .alert("The move was not saved", isPresented: Binding(get: { moveError != nil }, set: { if !$0 { moveError = nil } })) {
            Button("OK") { moveError = nil }
        } message: { Text(moveError ?? "") }
        .confirmationDialog(pendingLaneDeletion.map { "Delete “\($0.label)”?" } ?? "",
                            isPresented: Binding(get: { pendingLaneDeletion != nil }, set: { if !$0 { pendingLaneDeletion = nil } }),
                            titleVisibility: .visible) {
            Button("Delete List", role: .destructive) {
                if let lane = pendingLaneDeletion { store.deleteLane(lane) }
                pendingLaneDeletion = nil
            }
            Button("Cancel", role: .cancel) { pendingLaneDeletion = nil }
        } message: { Text("Its tasks move to the first remaining list.") }
    }

    private var counts: [TaskStatus: Int] {
        TaskListQuery.counts(scopedTasks, list: nil, search: state.search)
    }
    /// A project is a page of its own, so it is not counted or cleared here.
    private var hasFilters: Bool { !filter.isEmpty || !state.search.isEmpty }
    private func clearFilters() {
        filter = TaskFilter()
        state.search = ""
        status = .all
        sort = .manual
    }
    private func createTask(status: TaskBoardStatus? = nil) {
        state.createTask(in: store, status: status, lane: selectedList, priority: filter.priorities.single, type: filter.kinds.single?.type, cycle: filter.cycles.single)
    }

    private var projectSummary: String {
        #if FOGLIO_DEV
        if let project = state.taskProject.flatMap(store.plan.project(named:)) { return " · " + project.summary(people: store.people) }
        #endif
        return ""
    }

    private var header: some View {
        let done = scopedTasks.filter(\.done).count
        return VStack(spacing: 0) {
            PageHeader(title: state.taskProject ?? "All tasks", subtitle: "\(scopedTasks.count - done) open · \(done) completed" + projectSummary) {
                if let project = state.taskProject {
                    Menu {
                        #if FOGLIO_DEV
                        if let known = store.plan.project(named: project) { Button("Edit Project…") { editedProject = known } }
                        #endif
                        ProjectLogoActions(name: project, store: store)
                    } label: { ProjectMark(name: project, store: store, size: 36) }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                        .help(store.isTeam ? "Project details and logo" : "Project logo").accessibilityLabel(store.isTeam ? "Details and logo of \(project)" : "Logo for \(project)")
                }
            } actions: {
                Button { createTask() } label: {
                    Label("New task", icon: .plus)
                }.buttonStyle(.primaryAction)
            }
            PageToolbar {
                PageTabs(selection: $state.taskLayout, tabs: [(.board, "Board", .columns), (.list, "List", .list), (.timeline, "Timeline", .gantt)])
                    .accessibilityLabel("Task view")
                Spacer(minLength: 0)
                ThemedDropdown(title: "Manage board", theme: theme, symbol: .ellipsis, options: managementOptions)
            }
            TaskFilterBar(state: state, store: store, tasks: pageTasks, filter: $filter, active: hasFilters || status != .all || sort != .manual,
                          more: moreOptions, clear: clearFilters) { compact in
                if state.taskLayout == .board { groupMenu(compact: compact) }
            }
        }
    }

    private func groupMenu(compact: Bool) -> some View {
        HStack(spacing: 8) {
            if !compact { Text("Group by").font(Theme.font(.label)).foregroundStyle(theme.muted).fixedSize().accessibilityHidden(true) }
            ThemedDropdown(title: "Group by", theme: theme, value: compact && state.taskGrouping == .none ? "Group" : state.taskGrouping.label, outlined: true,
                           options: TaskGrouping.allCases.map { value in
                DropdownOption(value.label, selected: value == state.taskGrouping) { state.taskGrouping = value }
            }).fixedSize()
        }
    }

    private var moreOptions: [DropdownOption] {
        [
            .submenu("Show", TaskStatus.allCases.map { value in
                DropdownOption("\(value.label) (\(counts[value, default: 0]))", selected: status == value) { status = value }
            }, symbol: .listChecks),
            .submenu("Project", [DropdownOption("All projects", selected: state.taskProject == nil) { state.taskProject = nil }] + projects.map { value in
                DropdownOption(value, image: ProjectMark.image(value, store: store), selected: value == state.taskProject) { state.taskProject = value }
            }, symbol: .layers),
            .submenu("List", [DropdownOption("All lists", selected: selectedList == nil) { selectedList = nil }] + store.lanes.map { lane in
                DropdownOption(lane.label, selected: selectedList == lane) { selectedList = lane }
            }, symbol: .list),
            .divider,
            .submenu("Sort by", TaskSort.allCases.map { order in
                DropdownOption(order.label, selected: sort == order) { sort = order }
            }, symbol: .arrowUpDown)
        ]
    }

    /// Choices from the More menu, so none of them is only in a menu. The other
    /// filters show their own state, and the project is the page's title.
    private var activeFilters: [(label: String, clear: () -> Void)] {
        var filters: [(String, () -> Void)] = []
        if status != .all { filters.append((status.label, { status = .all })) }
        if let selectedList { filters.append((selectedList.label, { self.selectedList = nil })) }
        if sort != .manual { filters.append(("Sorted by \(sort.label.lowercased())", { sort = .manual })) }
        return filters
    }

    @ViewBuilder private var filterChips: some View {
        let filters = activeFilters
        if !filters.isEmpty {
            FlowLayout(spacing: 6) {
                ForEach(filters, id: \.label) { filter in FilterChip(label: filter.label, clear: filter.clear) }
            }
            .padding(.horizontal, Theme.Size.gutter).padding(.top, 12)
            .transition(.opacity)
        }
    }

    private var managementOptions: [DropdownOption] {
        var items = [DropdownOption("New list…", .plus) { laneEdit = LaneEdit(lane: nil, text: "") }]
        if access.editing(store) != nil { items.insert(DropdownOption("Manage statuses…", .circleDashed) { managingStatuses = true }, at: 0) }
        if let selectedList {
            items.append(DropdownOption("Rename list…", .pencil) { laneEdit = LaneEdit(lane: selectedList, text: selectedList.rawValue) })
            items.append(DropdownOption("Delete list…", .trash, enabled: store.lanes.count > 1) { pendingLaneDeletion = selectedList })
        }
        if store.isTeam { items += [.divider, DropdownOption("Recently deleted", .trash) { state.showingDeletedTasks = true }] }
        return items
    }

    private func columnOptions(_ workflow: TaskBoardStatus) -> [DropdownOption] {
        let index = store.statuses.firstIndex { $0.id == workflow.id } ?? 0
        guard let editing = access.editing(store) else { return [] }
        return [
            DropdownOption("Add task", .plus) { create(in: workflow) },
            DropdownOption(editing.hasColors ? "Edit status…" : "Rename status…", .pencil) { renamingStatus = workflow },
            DropdownOption("Move left", .arrowLeft, enabled: index > 0) { moveColumn(workflow, to: index - 1) },
            DropdownOption("Move right", .arrowRight, enabled: index < store.statuses.count - 1) {
                moveColumn(workflow, to: index + 1)
            },
            .divider,
            DropdownOption(workflow.isBuiltIn ? "Built-in status can’t be deleted" : "Delete status…", .trash,
                           enabled: !workflow.isBuiltIn) { deletingStatus = workflow }
        ]
    }

    private func moveColumn(_ workflow: TaskBoardStatus, to index: Int) {
        guard let editing = access.editing(store) else { return }
        Task { moveError = await editing.move(workflow.id, index) }
    }

    private var board: some View {
        TaskBoard(state: state, store: store, tasks: visible, filtered: hasFilters || status != .all, completing: completingTaskIDs,
                  laneOptions: columnOptions, onCreate: create, onAddLane: access.editing(store) != nil ? { managingStatuses = true } : nil, onMoved: { sort = .manual },
                  onError: { moveError = $0 }) { taskActions($0, cell: $1) }
    }

    private func addButton(_ workflow: TaskBoardStatus) -> some View {
        Button { create(in: workflow) } label: {
            GlyphIcon(.plus).foregroundStyle(theme.muted)
                .iconButtonFrame().hoverHighlight(theme, cornerRadius: Theme.Radius.small)
        }.buttonStyle(.flat).help("Add task to \(workflow.label)").accessibilityLabel("Add task to \(workflow.label)")
    }

    private var list: some View {
        GeometryReader { geometry in
            let columns = TaskTableColumn.fitting(geometry.size.width - 2 * Theme.Size.gutter, inProject: state.taskProject != nil)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
                    ForEach(store.statuses) { workflow in
                        let tasks = visible.filter { store.status(for: $0).id == workflow.id }
                        if !tasks.isEmpty {
                            SwiftUI.Section {
                                if !collapsedStatuses.contains(workflow.id) { listGroup(tasks, columns: columns) }
                                Color.clear.frame(height: 14)
                            } header: { listHeader(workflow, count: tasks.count) }
                        }
                    }
                    if visible.isEmpty { emptyList }
                }.padding(.horizontal, Theme.Size.gutter).padding(.bottom, 16)
            }
        }
    }

    private func listGroup(_ tasks: [TaskItem], columns: [TaskTableColumn]) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control)
        // Keep row identities scoped to their status group so moving a UUID
        // refreshes its captured completion state.
        return LazyVStack(alignment: .leading, spacing: 0) {
            TableHeader(columns: columns)
            ForEach(tasks) { task in listRow(task, columns: columns, last: task.id == tasks.last?.id) }
        }
        .background(theme.card, in: shape).clipShape(shape).overlay { shape.strokeBorder(theme.line).allowsHitTesting(false) }
        .padding(.top, 8).transition(.opacity)
    }

    private func listHeader(_ workflow: TaskBoardStatus, count: Int) -> some View {
        let open = !collapsedStatuses.contains(workflow.id)
        return StatusHeading(status: workflow, count: count, tint: state.appearance.laneTint) {
            Button { Motion.perform { collapsedStatuses.formSymmetricDifference([workflow.id]) } } label: {
                GlyphIcon(.chevronDown).foregroundStyle(theme.muted).rotationEffect(.degrees(open ? 0 : -90))
                    .iconButtonFrame().hoverHighlight(theme, cornerRadius: Theme.Radius.small)
            }.buttonStyle(.flat).padding(.leading, -7).padding(.trailing, -5)
                .help(open ? "Collapse" : "Expand").accessibilityLabel("\(open ? "Collapse" : "Expand") \(workflow.label)")
        } actions: { addButton(workflow) }
    }

    private func listRow(_ task: TaskItem, columns: [TaskTableColumn], last: Bool) -> some View {
        Button { state.openTask(task) } label: {
            TaskTableRow(task: task, columns: columns, store: store, showsProject: state.taskProject == nil,
                         animateCompletion: completingTaskIDs.contains(task.id))
                .overlay(alignment: .bottom) { if !last { Rectangle().fill(theme.lineSoft).frame(height: 1) } }
        }.buttonStyle(.flat)
            .overlay {
                TaskCardDragSource(taskID: task.id, onOpen: { state.openTask(task) }, onDragChanged: { draggedTaskID = $0 })
                    .accessibilityHidden(true)
            }
            .contextMenu { taskActions(task) }.help("Open \(task.label)")
            .modifier(TaskInsertionTarget(taskID: task.id, draggedID: draggedTaskID, theme: theme) { id, after in
                place(id, beside: task, after: after)
            })
    }

    private var emptyList: some View {
        let filtered = hasFilters || status != .all
        return EmptyMessage(filtered ? "No matching tasks" : "No tasks yet",
                            filtered ? "Change or clear the filters to see more." : "Add the first task to get started.") {
            if filtered { Button("Clear filters", action: clearFilters).buttonStyle(.secondaryAction) }
            else { Button("New task") { state.createTask(in: store) }.buttonStyle(.primaryAction) }
        }.padding(.top, 120)
    }

    /// A board passes the card's cell, as a grouped status spans several rows.
    @ViewBuilder private func taskActions(_ task: TaskItem, cell: [TaskItem]? = nil) -> some View {
        Button("Open task…") { state.openTask(task) }
        let peers = cell ?? visible.filter { store.status(for: $0).id == store.status(for: task).id }
        if let index = peers.firstIndex(where: { $0.id == task.id }) {
            Button("Move up") { place(task.id, beside: peers[index - 1], after: false) }.disabled(index == 0)
            Button("Move down") { place(task.id, beside: peers[index + 1], after: true) }.disabled(index == peers.count - 1)
        }
        Menu("Set status") {
            ForEach(store.statuses) { workflow in
                Button(workflow.label) { store.setStatus(taskId: task.id, statusID: workflow.id) }
                    .disabled(store.status(for: task).id == workflow.id)
            }
        }
        Menu("Set priority") {
            ForEach(TaskPriority.allCases) { priority in
                Button(priority.label) { var updated = task; updated.priority = priority; store.update(updated) }
            }
        }
        Menu("Set type") {
            ForEach(TaskKind.choices(subItems: task.kind.isSubItem)) { kind in
                Button(kind.label) { var updated = task; updated.setType(kind.type); store.update(updated) }
                    .disabled(task.kind == kind || (kind != .story && store.tasks.contains { $0.parentID == task.id }))
            }
        }
        Button("Copy ticket ID") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(task.ticketID, forType: .string) }
        Menu("Move to list") {
            ForEach(store.lanes) { lane in Button(lane.label) { store.move(taskId: task.id, to: lane) }.disabled(task.lane == lane) }
        }
        Divider()
        Button("Delete task", role: .destructive) { delete(task) }
    }

    private func place(_ id: UUID, beside task: TaskItem, after: Bool) {
        if store.placeTask(taskId: id, statusID: store.status(for: task).id, relativeTo: task.id,
                           after: after) { sort = .manual }
    }
    private func create(in workflow: TaskBoardStatus) {
        createTask(status: workflow)
    }
    private func delete(_ task: TaskItem) { state.deleteTask(task, in: store) }

    private var listNameField: some View {
        HStack(spacing: 8) {
            TextField("List name", text: Binding(get: { laneEdit?.text ?? "" }, set: { laneEdit?.text = $0 }))
                .font(Theme.font(.body)).focused($laneFieldFocused).inputField(focused: laneFieldFocused).frame(maxWidth: Theme.scaled(280))
                .onSubmit(commitLaneEdit).onExitCommand { laneEdit = nil }
            Button("Cancel") { laneEdit = nil }.buttonStyle(.secondaryAction)
            Button("Save", action: commitLaneEdit).buttonStyle(.primaryAction)
        }.onAppear { laneFieldFocused = true }
    }
    private func commitLaneEdit() {
        guard let edit = laneEdit, !edit.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if let lane = edit.lane { store.renameLane(lane, to: edit.text); selectedList = Lane(edit.text) }
        else if let lane = store.addLane(named: edit.text) { selectedList = lane }
        laneEdit = nil
    }
}

private struct LaneEdit { var lane: Lane?; var text: String }

/// One active filter, which its button removes.
private struct FilterChip: View {
    static var height: CGFloat { Theme.scaled(24) }
    let label: String
    let clear: () -> Void
    @Environment(\.theme) private var theme
    var body: some View {
        Button(action: clear) {
            HStack(spacing: 5) {
                Text(label).font(Theme.font(.label, .medium)).lineLimit(1)
                GlyphIcon(.x, .small)
            }
            .foregroundStyle(theme.accentDeep).padding(.leading, 9).padding(.trailing, 7).frame(height: Self.height)
            .background(theme.accentSoft, in: Capsule()).contentShape(Capsule())
        }.buttonStyle(.flat).help("Remove this filter").accessibilityLabel("Remove filter: \(label)")
    }
}
