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
    @State private var managingStatuses = false
    @State private var renamingStatus: TaskBoardStatus?
    @State private var columnMoveError: String?
    @State private var selectedPriority: TaskPriority?
    @State private var selectedType: TaskType?
    @State private var sort: TaskSort = .manual
    private var projects: [String] { Array(Set(store.tasks.compactMap(\.project).filter { !$0.isEmpty })).sorted() }
    private var theme: Theme { state.theme }
    private var scopedTasks: [TaskItem] {
        store.manuallyOrderedTasks.filter { (state.taskProject == nil || $0.project == state.taskProject) && (selectedPriority == nil || $0.taskPriority == selectedPriority)
            && (selectedType == nil || $0.taskType == selectedType) }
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
        selectedList != nil || selectedPriority != nil || selectedType != nil || !state.search.isEmpty
    }
    private func clearFilters() {
        selectedList = nil
        selectedPriority = nil
        selectedType = nil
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
                Button { state.createTask(in: store, lane: selectedList, priority: selectedPriority, type: selectedType) } label: {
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
            .submenu("Type", [DropdownOption("Any type", selected: selectedType == nil) { selectedType = nil }] + TaskType.allCases.map { type in
                DropdownOption(type.label, image: type.image, selected: type == selectedType) { selectedType = type }
            }, symbol: .shapes),
            .submenu("Priority", [DropdownOption("Any priority", selected: selectedPriority == nil) { selectedPriority = nil }] + TaskPriority.allCases.map { priority in
                DropdownOption(priority.label, priority.symbol, selected: priority == selectedPriority) { selectedPriority = priority }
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
        if let selectedType { filters.append((selectedType.label, { self.selectedType = nil })) }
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
            let available = geometry.size.width - 22
            let count = max(1, min(CGFloat(store.statuses.count), floor((available + 8) / 218)))
            let width = max(210, (available - 8 * (count - 1)) / count)
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(store.statuses) { workflow in
                        column(workflow, width: width, height: geometry.size.height - 11)
                    }
                }.padding(.bottom, 11)
                    .background(TaskDragAutoScroll(isDragging: draggedTaskID != nil, axis: .horizontal)
                        .allowsHitTesting(false).accessibilityHidden(true))
            }.padding(.horizontal, 11)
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
            HStack(spacing: 7) {
                StatusPill(status: workflow)
                Text("\(tasks.count)").font(Theme.font(.label, .medium)).monospacedDigit().foregroundStyle(theme.muted).fixedSize()
                    .accessibilityLabel(tasks.count == 1 ? "1 task" : "\(tasks.count) tasks")
                Spacer(minLength: 0)
                ThemedDropdown(title: "\(workflow.label) column options", theme: theme, symbol: .chevronDown, placeholder: true,
                               options: columnOptions(workflow))
            }.padding(.leading, 4)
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
                    if !showsSlot {
                        Button { create(in: workflow) } label: {
                            Label("Add task", icon: .plus).font(Theme.font(.label, .medium)).foregroundStyle(theme.muted)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(11)
                                .hoverHighlight(theme)
                        }.buttonStyle(.flat).accessibilityLabel("Add task to \(workflow.label)")
                    }
                }.padding(4)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: beforeID)
                    // Drops already land in place, so only other changes animate.
                    .animation(reduceMotion || draggedTaskID != nil ? nil : Motion.move, value: ids)
                    .background(TaskDragAutoScroll(isDragging: draggedTaskID != nil)
                        .allowsHitTesting(false).accessibilityHidden(true))
            }
            .anchorPreference(key: TaskColumnViewportKey.self, value: .bounds) { $0 }
        }
        .padding(8).frame(width: width, height: max(180, height), alignment: .topLeading)
        // A light wash of the status colour tells the lanes apart at a glance.
        .background(workflow.category.color(theme).opacity(state.appearance.laneTint), in: RoundedRectangle(cornerRadius: Theme.Radius.card))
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
            let due = !task.done && task.dueDate.map { Calendar.current.startOfDay(for: $0) <= Calendar.current.startOfDay(for: Clock.now()) } == true
            VStack(alignment: .leading, spacing: Theme.spaced(12)) {
                TaskTitle(task: task, theme: theme, font: Theme.font(.document), lineLimit: 3,
                          animateCompletion: completingTaskIDs.contains(task.id))
                // Inside a project, its name is already in the page title.
                if let project = task.project, !project.isEmpty, state.taskProject == nil { ProjectLabel(name: project, store: store) }
                HStack(spacing: 7) {
                    TypeMark(type: task.taskType)
                    Text(task.ticketID).font(Theme.font(.label, .medium)).monospacedDigit().foregroundStyle(theme.muted).lineLimit(1)
                    Spacer(minLength: 0)
                    // Only what needs attention; the rest is in the task itself.
                    if blocked {
                        GlyphIcon(.ban).foregroundStyle(theme.attention).help("Blocked")
                            .accessibilityElement(children: .ignore).accessibilityLabel("Blocked")
                    }
                    if due { DueLabel(task: task).fixedSize() }
                    if task.taskPriority != .none { PriorityMark(priority: task.taskPriority) }
                    if let name = task.assignee, !name.isEmpty { AssigneeMark(name: name, size: 24) }
                }.frame(height: Theme.scaled(24))
            }
            .padding(Theme.spaced(12)).frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
            .overlay { RoundedRectangle(cornerRadius: Theme.Radius.control).strokeBorder(theme.line) }
            .shadow(color: .black.opacity(state.appearance.shadows ? 0.07 : 0), radius: 1, y: 1)
            .hoverHighlight(theme, cornerRadius: Theme.Radius.control)
        }.buttonStyle(.flat)
            .tracksTaskFrame(task.id, in: state)
            .overlay {
                TaskCardDragSource(taskID: task.id, onOpen: { state.openTask(task) },
                                   onDragChanged: { draggedTaskID = $0; if $0 == nil { boardDragHover = nil } },
                                   onLift: { draggedTaskSize = $0 })
                    .accessibilityHidden(true)
            }
            .contextMenu { taskActions(task) }.help("Open \(task.label)")
            .anchorPreference(key: TaskCardBoundsKey.self, value: .bounds) { [task.id: $0] }
    }

    private func chip(_ text: String, symbol: Glyph? = nil, color: Color? = nil) -> some View {
        HStack(spacing: 4) {
            if let symbol { GlyphIcon(symbol, .small) }
            Text(text).font(Theme.font(.caption)).lineLimit(1)
        }
        .foregroundStyle(color ?? theme.muted).padding(.horizontal, 6).frame(height: Theme.scaled(19))
        .overlay { RoundedRectangle(cornerRadius: Theme.Radius.small).strokeBorder(theme.line) }
    }

    private var list: some View {
        GeometryReader { geometry in
            let wide = geometry.size.width >= 760
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
                    ForEach(store.statuses) { workflow in
                        let tasks = visible.filter { store.status(for: $0).id == workflow.id }
                        if !tasks.isEmpty {
                            SwiftUI.Section {
                                // Keep row identities scoped to their status group so
                                // moving a UUID refreshes its captured completion state.
                                LazyVStack(alignment: .leading, spacing: 0) {
                                    ForEach(tasks) { task in listRow(task, wide: wide) }
                                }.padding(.bottom, 10)
                            } header: { listHeader(workflow, count: tasks.count) }
                        }
                    }
                    if visible.isEmpty { emptyList }
                }.padding(.horizontal, 11).padding(.bottom, 16)
            }
        }
    }

    private func listHeader(_ workflow: TaskBoardStatus, count: Int) -> some View {
        HStack(spacing: 8) {
            statusIcon(workflow)
            Text(workflow.label).font(Theme.font(.body, .semibold)).foregroundStyle(theme.text)
            Text("\(count)").font(Theme.font(.label)).monospacedDigit().foregroundStyle(theme.muted)
            Spacer()
            Button { create(in: workflow) } label: {
                GlyphIcon(.plus).foregroundStyle(theme.muted)
                    .iconButtonFrame().hoverHighlight(theme, cornerRadius: Theme.Radius.small)
            }.buttonStyle(.flat).help("Add task to \(workflow.label)").accessibilityLabel("Add task to \(workflow.label)")
        }
        .padding(.leading, 10).padding(.trailing, 6).frame(height: Theme.Size.row)
        // Opaque beneath the tint, because rows scroll under a pinned header.
        .background(theme.track, in: RoundedRectangle(cornerRadius: Theme.Radius.control)).background(theme.page)
        .accessibilityElement(children: .contain)
    }

    private func listRow(_ task: TaskItem, wide: Bool) -> some View {
        let children = store.tasks.filter { $0.parentID == task.id }
        let blocked = store.tasks.contains { (task.blockedBy ?? []).contains($0.id) && !$0.done }
        return Button { state.openTask(task) } label: {
            HStack(spacing: 10) {
                PriorityMark(priority: task.taskPriority)
                TypeMark(type: task.taskType)
                Text(task.ticketID).font(Theme.font(.label)).monospacedDigit().foregroundStyle(theme.muted).lineLimit(1)
                    .frame(minWidth: Theme.scaled(50), alignment: .leading).fixedSize()
                statusIcon(store.status(for: task))
                TaskTitle(task: task, theme: theme, font: Theme.font(.body, .medium), lineLimit: 1,
                          animateCompletion: completingTaskIDs.contains(task.id)).layoutPriority(1)
                if blocked { chip("Blocked", symbol: .ban, color: theme.attention).fixedSize() }
                if !children.isEmpty { chip("\(children.filter(\.done).count) of \(children.count)", symbol: .listChecks).fixedSize() }
                Spacer(minLength: 8)
                if wide {
                    ForEach((task.labels ?? []).prefix(2), id: \.self) { chip($0) }
                    if store.lanes.count > 1 && selectedList == nil {
                        Text(task.lane.label).font(Theme.font(.label)).foregroundStyle(theme.muted).lineLimit(1)
                    }
                    if let project = task.project, !project.isEmpty, state.taskProject == nil {
                        ProjectLabel(name: project, store: store).frame(width: Theme.scaled(112), alignment: .leading)
                    }
                } else if let project = task.project, !project.isEmpty, state.taskProject == nil {
                    ProjectMark(name: project, store: store).help(project)
                        .accessibilityElement(children: .ignore).accessibilityLabel("Project \(project)")
                }
                Group { if let name = task.assignee, !name.isEmpty { AssigneeMark(name: name) } else { Color.clear } }
                    .frame(width: 20, height: 20)
                Group { if task.dueDate != nil { DueLabel(task: task) } else { Color.clear } }
                    .frame(width: Theme.scaled(48), height: Theme.scaled(16), alignment: .trailing)
            }
            .padding(.horizontal, 10).frame(height: Theme.Size.listRow).hoverHighlight(theme, cornerRadius: Theme.Radius.control)
            .overlay(alignment: .bottom) { Rectangle().fill(theme.lineSoft).frame(height: 1) }
        }.buttonStyle(.flat)
            .tracksTaskFrame(task.id, in: state)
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
            ForEach(TaskType.allCases) { type in
                Button(type.label) { var updated = task; updated.type = type; store.update(updated) }.disabled(task.taskType == type)
            }
        }
        Button("Copy ticket ID") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(task.ticketID, forType: .string) }
        Menu("Move to list") {
            ForEach(store.lanes) { lane in Button(lane.label) { store.move(taskId: task.id, to: lane) }.disabled(task.lane == lane) }
        }
        Divider()
        Button("Delete task", role: .destructive) { delete(task) }
    }

    private func statusIcon(_ workflow: TaskBoardStatus) -> some View { StatusMark(status: workflow) }
    private func place(_ id: UUID, beside task: TaskItem, after: Bool) {
        if store.placeTask(taskId: id, statusID: store.status(for: task).id, relativeTo: task.id,
                           after: after) { sort = .manual }
    }
    private func create(in workflow: TaskBoardStatus) {
        state.createTask(in: store, status: workflow, lane: selectedList, priority: selectedPriority, type: selectedType)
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
