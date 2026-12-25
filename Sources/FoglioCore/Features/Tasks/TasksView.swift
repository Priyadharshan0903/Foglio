import SwiftUI

struct TasksView: View {
    @Bindable var state: AppState
    let store: Store
    @State private var status: TaskStatus = .all
    @State private var selectedList: Lane?
    @State private var laneEdit: LaneEdit?
    @FocusState private var laneFieldFocused: Bool
    @State private var pendingLaneDeletion: Lane?
    @State private var draggedTaskID: UUID?
    @State private var draggedTaskSize = CGSize(width: 300, height: 120)
    @State private var boardDragHover: TaskBoardDragHover?
    @State private var completingTaskIDs: Set<UUID> = []
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private var reduceMotion: Bool { Motion.isReduced(systemReduceMotion) }
    @State private var collapsedStatuses: Set<String> = []
    @State private var managingStatuses = false
    @State private var renamingStatus: TaskBoardStatus?
    @State private var columnMoveError: String?
    @State private var selectedPriority: TaskPriority?
    @State private var selectedKind: TaskKind?
    @State private var sort: TaskSort = .manual
    private var projects: [String] { Array(Set(store.tasks.compactMap(\.project).filter { !$0.isEmpty })).sorted() }
    private var theme: Theme { state.theme }
    private var scopedTasks: [TaskItem] {
        store.manuallyOrderedTasks.filter { (state.taskProject == nil || $0.project == state.taskProject) && (selectedPriority == nil || $0.taskPriority == selectedPriority)
            && (selectedKind == nil || $0.kind == selectedKind) }
    }
    private var visible: [TaskItem] {
        sort.ordered(TaskListQuery.filtered(scopedTasks, status: status, list: selectedList, search: state.search, preservingOrder: sort == .manual))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            filterChips
            if laneEdit != nil { listNameField.padding(.horizontal, 24).padding(.bottom, 12) }
            Group {
                switch state.taskLayout {
                case .board: board.transition(.opacity)
                case .list: list.transition(.opacity)
                case .timeline: TaskTimeline(tasks: visible, state: state, store: store, onOpen: { state.openTask($0) }).transition(.opacity)
                }
            }.motion(Motion.fade, value: state.taskLayout)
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
        .onChange(of: store.lanes) { _, lanes in
            if let selectedList, !lanes.contains(selectedList) { self.selectedList = nil }
        }
        .sheet(isPresented: $managingStatuses) { TaskStatusManager(store: store, theme: theme) }
        .sheet(item: $renamingStatus) { TaskStatusManager(store: store, theme: theme, renaming: $0) }
        .alert("The column order was not saved", isPresented: Binding(get: { columnMoveError != nil }, set: { if !$0 { columnMoveError = nil } })) {
            Button("OK") { columnMoveError = nil }
        } message: { Text(columnMoveError ?? "") }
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
        TaskListQuery.counts(scopedTasks, list: selectedList, search: state.search)
    }
    /// A project is a page of its own, so it is not counted or cleared here.
    private var hasFilters: Bool {
        selectedList != nil || selectedPriority != nil || selectedKind != nil || !state.search.isEmpty
    }
    private func clearFilters() {
        selectedList = nil
        selectedPriority = nil
        selectedKind = nil
        state.search = ""
        status = .all
        sort = .manual
    }

    private var header: some View {
        let done = scopedTasks.filter(\.done).count
        return VStack(spacing: 0) {
            PageHeader(title: state.taskProject ?? "All tasks", subtitle: "\(scopedTasks.count - done) open · \(done) completed") {
                if let project = state.taskProject {
                    Menu { ProjectLogoActions(name: project, store: store) } label: { ProjectMark(name: project, store: store, size: 36) }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                        .help("Project logo").accessibilityLabel("Logo for \(project)")
                }
            } actions: {
                Button { state.createTask(in: store, lane: selectedList, priority: selectedPriority, type: selectedKind?.type) } label: {
                    Label("New task", icon: .plus)
                }.buttonStyle(.primaryAction)
            }
            PageToolbar {
                PageTabs(selection: $state.taskLayout, tabs: [(.board, "Board", .columns), (.list, "List", .list), (.timeline, "Timeline", .gantt)])
                    .accessibilityLabel("Task view")
                Spacer(minLength: 0)
                PageFilterField(state: state, placeholder: "Filter tasks")
                ThemedDropdown(title: "Filter and sort", theme: theme, value: "Filter", symbol: .listFilter, outlined: true, options: filterOptions).fixedSize()
                ThemedDropdown(title: "Manage board", theme: theme, symbol: .ellipsis, options: managementOptions)
            }
        }
    }

    private var filterOptions: [DropdownOption] {
        [
            .submenu("Show", TaskStatus.allCases.map { value in
                DropdownOption("\(value.label) (\(counts[value, default: 0]))", selected: status == value) { status = value }
            }, symbol: .listChecks),
            .submenu("Project", [DropdownOption("All projects", selected: state.taskProject == nil) { state.taskProject = nil }] + projects.map { value in
                DropdownOption(value, image: ProjectMark.image(value, store: store), selected: value == state.taskProject) { state.taskProject = value }
            }, symbol: .layers),
            .submenu("Type", [DropdownOption("Any type", selected: selectedKind == nil) { selectedKind = nil }] + TaskKind.allCases.map { kind in
                DropdownOption(kind.label, image: kind.image, selected: kind == selectedKind) { selectedKind = kind }
            }, symbol: .shapes),
            .submenu("Priority", [DropdownOption("Any priority", selected: selectedPriority == nil) { selectedPriority = nil }] + TaskPriority.allCases.map { priority in
                DropdownOption(priority.label, image: priority.image(theme), selected: priority == selectedPriority) { selectedPriority = priority }
            }, symbol: .chart),
            .submenu("List", [DropdownOption("All lists", selected: selectedList == nil) { selectedList = nil }] + store.lanes.map { lane in
                DropdownOption(lane.label, selected: selectedList == lane) { selectedList = lane }
            }, symbol: .list),
            .divider,
            .submenu("Sort by", TaskSort.allCases.map { order in
                DropdownOption(order.label, selected: sort == order) { sort = order }
            }, symbol: .arrowUpDown)
        ]
    }

    /// Everything that hides or reorders tasks, so none of it is only in a menu.
    /// The project is already the page's title.
    private var activeFilters: [(label: String, clear: () -> Void)] {
        var filters: [(String, () -> Void)] = []
        if status != .all { filters.append((status.label, { status = .all })) }
        if let selectedKind { filters.append((selectedKind.label, { self.selectedKind = nil })) }
        if let selectedPriority { filters.append((selectedPriority.label, { self.selectedPriority = nil })) }
        if let selectedList { filters.append((selectedList.label, { self.selectedList = nil })) }
        if sort != .manual { filters.append(("Sorted by \(sort.label.lowercased())", { sort = .manual })) }
        return filters
    }

    @ViewBuilder private var filterChips: some View {
        let filters = activeFilters
        if !filters.isEmpty {
            FlowLayout(spacing: 6) {
                ForEach(filters, id: \.label) { filter in FilterChip(label: filter.label, clear: filter.clear) }
                Button("Clear all") { clearFilters() }.buttonStyle(.flat)
                    .font(Theme.font(.label, .medium)).foregroundStyle(theme.accentDeep).frame(height: FilterChip.height).padding(.horizontal, 4)
            }
            .padding(.horizontal, Theme.Size.gutter).padding(.top, 12)
            .transition(.opacity)
        }
    }

    private var managementOptions: [DropdownOption] {
        var items = [
            DropdownOption("Manage statuses…", .circleDashed) { managingStatuses = true },
            DropdownOption("New list…", .plus) { laneEdit = LaneEdit(lane: nil, text: "") }
        ]
        if let selectedList {
            items.append(DropdownOption("Rename list…", .pencil) { laneEdit = LaneEdit(lane: selectedList, text: selectedList.rawValue) })
            items.append(DropdownOption("Delete list…", .trash, enabled: store.lanes.count > 1) { pendingLaneDeletion = selectedList })
        }
        return items
    }

    private func columnOptions(_ workflow: TaskBoardStatus) -> [DropdownOption] {
        let index = store.statuses.firstIndex { $0.id == workflow.id } ?? 0
        return [
            DropdownOption("Add task", .plus) { create(in: workflow) },
            DropdownOption("Rename status…", .pencil) { renamingStatus = workflow },
            DropdownOption("Move left", .arrowLeft, enabled: index > 0) { moveColumn(workflow, to: index - 1) },
            DropdownOption("Move right", .arrowRight, enabled: index < store.statuses.count - 1) {
                moveColumn(workflow, to: index + 1)
            }
        ]
    }

    private func moveColumn(_ workflow: TaskBoardStatus, to index: Int) {
        columnMoveError = store.failure { try store.updateStatus(id: workflow.id, position: index) }
    }

    private var board: some View {
        GeometryReader { geometry in
            // Start and end on whole columns even when extra statuses need scrolling.
            let gap: CGFloat = 12, least = Theme.scaled(226)
            let available = geometry.size.width - 2 * Theme.Size.gutter
            let count = max(1, min(CGFloat(store.statuses.count), floor((available + gap) / (least + gap))))
            let width = max(least, (available - gap * (count - 1)) / count)
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: gap) {
                    ForEach(store.statuses) { workflow in
                        column(workflow, width: width, height: geometry.size.height - 32)
                    }
                }.padding(.top, 16).padding(.horizontal, Theme.Size.gutter)
                    .background(TaskDragAutoScroll(isDragging: draggedTaskID != nil, axis: .horizontal)
                        .allowsHitTesting(false).accessibilityHidden(true))
            }
        }
    }

    private func column(_ workflow: TaskBoardStatus, width: CGFloat, height: CGFloat) -> some View {
        let tasks = visible.filter { store.status(for: $0).id == workflow.id }
        let peers = tasks.filter { $0.id != draggedTaskID }
        let ids = tasks.map(\.id)
        let sourceInLane = draggedTaskID.map { ids.contains($0) } ?? false
        let showsSlot = draggedTaskID != nil && (boardDragHover?.statusID == workflow.id ||
            (boardDragHover == nil && sourceInLane))
        let slot = draggedTaskID.map {
            TaskLaneDragLayout.index(taskIDs: ids, sourceID: $0, placement: boardDragHover?.placement,
                                     restoringSource: boardDragHover == nil)
        } ?? 0
        let beforeID = showsSlot && slot < peers.count ? peers[slot].id : nil
        return VStack(alignment: .leading, spacing: 10) {
            StatusHeading(status: workflow, count: tasks.count, tint: state.appearance.laneTint) {
                HStack(spacing: 0) {
                    ThemedDropdown(title: "\(workflow.label) column options", theme: theme, symbol: .ellipsis, placeholder: true,
                                   options: columnOptions(workflow))
                    addButton(workflow)
                }
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(tasks) { task in
                        if showsSlot && task.id == beforeID {
                            TaskDropPlaceholder(height: draggedTaskSize.height, theme: theme).padding(.bottom, 8)
                        }
                        // Keep the native drag source mounted until AppKit ends
                        // its session, but remove its occupied space immediately.
                        card(task).frame(height: task.id == draggedTaskID ? 0 : nil)
                            .opacity(task.id == draggedTaskID ? 0 : 1).clipped()
                            .padding(.bottom, task.id == draggedTaskID ? 0 : 8)
                            .transition(.scale(scale: 0.96).combined(with: .opacity))
                    }
                    if showsSlot && beforeID == nil {
                        TaskDropPlaceholder(height: draggedTaskSize.height, theme: theme).padding(.bottom, 8)
                    }
                    if tasks.isEmpty && !showsSlot && (hasFilters || status != .all) {
                        Text("No matching tasks").font(Theme.font(.label)).foregroundStyle(theme.muted)
                            .frame(maxWidth: .infinity, minHeight: 34)
                    }
                }.padding(.bottom, 8)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: beforeID)
                    // Drops already land in place, so only other changes animate.
                    .animation(reduceMotion || draggedTaskID != nil ? nil : Motion.move, value: ids)
                    .background(TaskDragAutoScroll(isDragging: draggedTaskID != nil)
                        .allowsHitTesting(false).accessibilityHidden(true))
            }
            .anchorPreference(key: TaskColumnViewportKey.self, value: .bounds) { $0 }
        }
        .padding(8).frame(width: width, height: max(180, height), alignment: .topLeading)
        // An outlined lane on its own wash, so neighbours stay apart even when empty.
        .background {
            let shape = RoundedRectangle(cornerRadius: Theme.Radius.card)
            shape.fill(workflow.vivid(theme).opacity(state.appearance.laneTint * 0.45))
                .overlay { shape.strokeBorder(theme.line) }
        }
        .modifier(TaskColumnDropTarget(taskIDs: ids, draggedID: draggedTaskID, theme: theme, onDrop: { id, placement in
            if store.placeTask(taskId: id, statusID: workflow.id, relativeTo: placement?.anchorID,
                               after: placement?.after ?? false) { sort = .manual }
        }, onHover: { placement in
            guard let draggedTaskID else { return }
            let index = TaskLaneDragLayout.index(taskIDs: ids, sourceID: draggedTaskID, placement: placement)
            let hover = TaskBoardDragHover(statusID: workflow.id,
                placement: TaskLaneDragLayout.placement(at: index, taskIDs: ids, sourceID: draggedTaskID))
            if boardDragHover != hover { boardDragHover = hover }
        }, onExit: {
            if boardDragHover?.statusID == workflow.id { boardDragHover = nil }
        }))
    }

    private func card(_ task: TaskItem) -> some View {
        Button { state.openTask(task) } label: {
            let blocked = store.tasks.contains { (task.blockedBy ?? []).contains($0.id) && !$0.done }
            let children = store.tasks.filter { $0.parentID == task.id }
            let files = task.attachments?.count ?? 0
            let summary = task.summary, assignee = task.assignee ?? "", shape = RoundedRectangle(cornerRadius: Theme.Radius.card)
            VStack(alignment: .leading, spacing: Theme.spaced(10)) {
                HStack(spacing: 7) {
                    TypeMark(kind: task.kind)
                    Text(task.ticketID).font(Theme.font(.label, .medium)).monospacedDigit().foregroundStyle(theme.muted).lineLimit(1)
                    Spacer(minLength: 0)
                    DueLabel(task: task, chip: true).fixedSize()
                }.frame(height: Theme.scaled(22))
                VStack(alignment: .leading, spacing: 4) {
                    if task.kind.isSubItem, let parent = store.parent(of: task) { ParentLabel(parent: parent) }
                    TaskTitle(task: task, theme: theme, font: Theme.font(.document, .medium), lineLimit: 2,
                              animateCompletion: completingTaskIDs.contains(task.id))
                    if !summary.isEmpty { Text(summary).font(Theme.font(.body)).foregroundStyle(theme.muted).lineLimit(1) }
                }
                // Inside a project, its name is already in the page title.
                if let project = task.project, !project.isEmpty, state.taskProject == nil { ProjectLabel(name: project, store: store) }
                if !children.isEmpty { SubItemProgress(done: children.filter(\.done).count, total: children.count) }
                if task.taskPriority != .none || blocked || files > 0 || !assignee.isEmpty {
                    Rectangle().fill(theme.lineSoft).frame(height: 1)
                    HStack(spacing: 6) {
                        if task.taskPriority != .none { PriorityChip(priority: task.taskPriority) }
                        if blocked { TaskChip(text: "Blocked", symbol: .ban, color: theme.attention) }
                        Spacer(minLength: 0)
                        if files > 0 {
                            HStack(spacing: 3) { GlyphIcon(.paperclip, .small); Text("\(files)").font(Theme.font(.label)).monospacedDigit() }
                                .foregroundStyle(theme.muted).fixedSize()
                                .accessibilityElement(children: .ignore).accessibilityLabel(files == 1 ? "1 attachment" : "\(files) attachments")
                        }
                        if !assignee.isEmpty { AssigneeMark(name: assignee, size: Theme.scaled(24)) }
                    }.frame(height: Theme.scaled(24))
                }
            }
            .padding(Theme.spaced(13)).frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.card, in: shape).overlay { shape.strokeBorder(theme.line) }
            .shadow(color: .black.opacity(state.appearance.shadows ? 0.05 : 0), radius: 1, y: 1)
            .hoverHighlight(theme, cornerRadius: Theme.Radius.card)
        }.buttonStyle(.flat)
            .overlay {
                TaskCardDragSource(taskID: task.id, onOpen: { state.openTask(task) },
                                   onDragChanged: { draggedTaskID = $0; if $0 == nil { boardDragHover = nil } },
                                   onLift: { draggedTaskSize = $0 })
                    .accessibilityHidden(true)
            }
            .contextMenu { taskActions(task) }.help("Open \(task.label)")
            .anchorPreference(key: TaskCardBoundsKey.self, value: .bounds) { [task.id: $0] }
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
                }.padding(.horizontal, Theme.Size.gutter).padding(.vertical, 16)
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
        return VStack(spacing: 6) {
            Text(filtered ? "No matching tasks" : "No tasks yet").font(Theme.font(.heading, .semibold)).foregroundStyle(theme.text)
            Text(filtered ? "Change or clear the filters to see more." : "Add the first task to get started.")
                .font(Theme.font(.body)).foregroundStyle(theme.muted)
            Group {
                if filtered { Button("Clear filters", action: clearFilters).buttonStyle(.secondaryAction) }
                else { Button("New task") { state.createTask(in: store) }.buttonStyle(.primaryAction) }
            }.padding(.top, 10)
        }.frame(maxWidth: .infinity).padding(.top, 120)
    }

    @ViewBuilder private func taskActions(_ task: TaskItem) -> some View {
        Button("Open task…") { state.openTask(task) }
        let peers = visible.filter { store.status(for: $0).id == store.status(for: task).id }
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
        state.createTask(in: store, status: workflow, lane: selectedList, priority: selectedPriority, type: selectedKind?.type)
    }
    private func delete(_ task: TaskItem) { state.deleteTask(task, in: store) }

    private var listNameField: some View {
        HStack(spacing: 12) {
            TextField("List name", text: Binding(get: { laneEdit?.text ?? "" }, set: { laneEdit?.text = $0 }))
                .textFieldStyle(.plain).focused($laneFieldFocused).onSubmit(commitLaneEdit).onExitCommand { laneEdit = nil }
            Button("Cancel") { laneEdit = nil }.buttonStyle(.flat)
            Button("Save", action: commitLaneEdit).buttonStyle(.flat).foregroundStyle(theme.accentDeep)
        }
        .font(Theme.font(.body)).foregroundStyle(theme.text).padding(14).background(theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card)).onAppear { laneFieldFocused = true }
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
