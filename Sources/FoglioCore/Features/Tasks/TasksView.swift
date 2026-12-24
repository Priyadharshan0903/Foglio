import SwiftUI

struct TasksView: View {
    @Bindable var state: AppState
    let store: Store
    @State private var status: TaskStatus = .all
    @State private var selectedList: Lane?
    @State private var taskEdit: TaskPresentation?
    @State private var laneEdit: LaneEdit?
    @FocusState private var laneFieldFocused: Bool
    @State private var pendingLaneDeletion: Lane?
    @State private var deletedTask: TaskItem?
    @State private var draggedTaskID: UUID?
    @State private var draggedTaskSize = CGSize(width: 300, height: 120)
    @State private var boardDragHover: TaskBoardDragHover?
    @State private var completingTaskIDs: Set<UUID> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var managingStatuses = false
    @State private var selectedProject: String?
    @State private var selectedPriority: TaskPriority?
    @State private var sort: TaskSort = .manual
    private var projects: [String] { Array(Set(store.tasks.compactMap(\.project).filter { !$0.isEmpty })).sorted() }
    private var theme: Theme { state.theme }
    private var scopedTasks: [TaskItem] {
        store.manuallyOrderedTasks.filter { (selectedProject == nil || $0.project == selectedProject) && (selectedPriority == nil || $0.taskPriority == selectedPriority) }
    }
    private var visible: [TaskItem] {
        sort.ordered(TaskListQuery.filtered(scopedTasks, status: status, list: selectedList, search: state.search, preservingOrder: sort == .manual))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            filters
            if laneEdit != nil { listNameField.padding(.horizontal, 24).padding(.bottom, 12) }
            if let deletedTask {
                HStack {
                    Text("Task deleted").foregroundStyle(theme.muted)
                    Spacer()
                    Button("Undo") { store.addTask(deletedTask); self.deletedTask = nil }
                        .buttonStyle(.flat).foregroundStyle(theme.accentDeep)
                }
                .font(Typo.sans(12)).padding(10).background(theme.accentSoft)
                .clipShape(RoundedRectangle(cornerRadius: 7)).padding(.horizontal, 24).padding(.bottom, 12)
            }
            if state.taskLayout == .board { board } else { list }
        }
        .background(theme.bg).tint(theme.accentDeep)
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
        .sheet(item: $taskEdit) { presentation in
            TaskDetailEditor(task: presentation.task, isNew: presentation.isNew, store: store,
                             theme: theme,
                             closeOnOutsideClick: $state.closeTaskOnOutsideClick,
                             onClose: { taskEdit = nil },
                             onDelete: { delete(presentation.task); taskEdit = nil })
        }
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
    private var hasFilters: Bool {
        selectedList != nil || selectedPriority != nil || selectedProject != nil || !state.search.isEmpty
    }
    private var header: some View {
        HStack(spacing: 14) {
            Text("Tasks").font(Typo.sans(22, .semibold)).foregroundStyle(theme.text).accessibilityAddTraits(.isHeader)
            if counts[.all, default: 0] > 0 {
                Text("\(counts[.open, default: 0]) open · \(counts[.completed, default: 0]) completed")
                    .font(Typo.sans(12)).monospacedDigit().foregroundStyle(theme.muted)
            }
            Spacer()
            if hasFilters {
                Button("Clear filters") {
                    selectedList = nil
                    selectedPriority = nil
                    selectedProject = nil
                    state.search = ""
                    status = .all
                }.buttonStyle(.flat).foregroundStyle(theme.muted).font(Typo.sans(12))
            }
            Button { create(in: store.statuses.first { $0.id == "todo" }!) } label: {
                Label("New task", systemImage: "plus")
                    .font(Typo.sans(12, .semibold)).foregroundStyle(theme.bg)
                    .padding(.horizontal, 13).frame(height: 32)
                    .background(theme.text, in: RoundedRectangle(cornerRadius: 7))
            }.buttonStyle(.flat)
        }.padding(.horizontal, 24).padding(.vertical, 18)
    }

    private var filters: some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                layoutButton(.board, symbol: "rectangle.split.3x1", label: "Board")
                layoutButton(.list, symbol: "list.bullet", label: "List")
            }.padding(2).background(theme.field, in: RoundedRectangle(cornerRadius: 7))
            TaskStatusFilter(selection: $status, counts: counts, theme: theme)
            Spacer(minLength: 0)
            ViewThatFits(in: .horizontal) {
                filterButtons(compact: false).fixedSize()
                filterButtons(compact: true)
            }
        }
        .padding(.horizontal, 24).padding(.bottom, 14)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1) }
    }

    private func filterButtons(compact: Bool) -> some View {
        HStack(spacing: 2) {
            ThemedDropdown(title: "Project", theme: theme, value: compact ? nil : selectedProject ?? "Project",
                           symbol: "square.stack", placeholder: selectedProject == nil,
                           search: projects.count > 7 ? "Find project" : nil, options: [
                DropdownOption("All projects", selected: selectedProject == nil) { selectedProject = nil }
            ] + projects.map { value in
                DropdownOption(value, selected: value == selectedProject) { selectedProject = value }
            }).frame(maxWidth: compact ? 32 : 145)
            ThemedDropdown(title: "Priority", theme: theme, value: compact ? nil : selectedPriority?.label ?? "Priority",
                           symbol: selectedPriority?.symbol ?? "chart.bar", placeholder: selectedPriority == nil, options: [
                DropdownOption("Any priority", selected: selectedPriority == nil) { selectedPriority = nil }
            ] + TaskPriority.allCases.map { priority in
                DropdownOption(priority.label, priority.symbol, selected: priority == selectedPriority) { selectedPriority = priority }
            })
            ThemedDropdown(title: "List", theme: theme, value: compact ? nil : selectedList?.label ?? "All lists",
                           symbol: "list.bullet", placeholder: selectedList == nil, search: store.lanes.count > 7 ? "Find list" : nil,
                           options: [DropdownOption("All lists", selected: selectedList == nil) { selectedList = nil }] +
                store.lanes.map { lane in
                    DropdownOption(lane.label, selected: selectedList == lane) { selectedList = lane }
                }).frame(maxWidth: compact ? 32 : 145)
            Divider().overlay(theme.line).frame(height: 16).padding(.horizontal, 6)
            ThemedDropdown(title: "Sort tasks", theme: theme, symbol: "arrow.up.arrow.down",
                           placeholder: sort == .manual, options: TaskSort.allCases.map { order in
                DropdownOption(order.label, selected: sort == order) { sort = order }
            }).accessibilityValue(sort.label)
            ThemedDropdown(title: "Manage board", theme: theme, symbol: "ellipsis", options: managementOptions)
        }
    }

    private var managementOptions: [DropdownOption] {
        var items = [
            DropdownOption("Manage statuses…", "circle.dotted") { managingStatuses = true },
            DropdownOption("New list…", "plus") { laneEdit = LaneEdit(lane: nil, text: "") }
        ]
        if let selectedList {
            items.append(DropdownOption("Rename list…", "pencil") { laneEdit = LaneEdit(lane: selectedList, text: selectedList.rawValue) })
            items.append(DropdownOption("Delete list…", "trash", enabled: store.lanes.count > 1) { pendingLaneDeletion = selectedList })
        }
        return items
    }

    private func layoutButton(_ layout: TaskLayout, symbol: String, label: String) -> some View {
        let active = state.taskLayout == layout
        return Button { state.taskLayout = layout } label: {
            Image(systemName: symbol).font(.system(size: 12))
                .foregroundStyle(active ? theme.accentDeep : theme.muted).frame(width: 30, height: 27)
                .background(active ? theme.accentSoft : .clear).clipShape(RoundedRectangle(cornerRadius: 5))
                .hoverHighlight(theme, cornerRadius: 5, active: !active)
        }.buttonStyle(.flat).help(label).accessibilityLabel(label)
            .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var board: some View {
        GeometryReader { geometry in
            // Start and end on whole columns even when extra statuses need scrolling.
            let available = geometry.size.width - 32
            let count = max(1, min(CGFloat(store.statuses.count), floor((available + 4) / 214)))
            let width = max(210, (available - 4 * (count - 1)) / count)
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 4) {
                    ForEach(store.statuses) { workflow in
                        column(workflow, width: width, height: geometry.size.height - 20)
                    }
                }.padding(.vertical, 10)
                    .background(TaskDragAutoScroll(isDragging: draggedTaskID != nil, axis: .horizontal)
                        .allowsHitTesting(false).accessibilityHidden(true))
            }.padding(.horizontal, 16)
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
                statusIcon(workflow)
                Text(workflow.label).font(Typo.sans(12.5, .semibold)).foregroundStyle(theme.text).lineLimit(1).help(workflow.name)
                Text("\(tasks.count)").font(Typo.sans(11.5)).monospacedDigit().foregroundStyle(theme.muted)
                Spacer(minLength: 0)
                Button { managingStatuses = true } label: {
                    Image(systemName: "ellipsis").font(.system(size: 12)).foregroundStyle(theme.muted)
                        .frame(width: 24, height: 26).hoverHighlight(theme, cornerRadius: 5)
                }.buttonStyle(.flat).help("Rename or reorder statuses").accessibilityLabel("Manage statuses")
                Button { create(in: workflow) } label: {
                    Image(systemName: "plus").font(.system(size: 12)).foregroundStyle(theme.muted)
                        .frame(width: 26, height: 26).hoverHighlight(theme, cornerRadius: 5)
                }.buttonStyle(.flat).help("Add task to \(workflow.label)").accessibilityLabel("Add task to \(workflow.label)")
            }.padding(.horizontal, 4)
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
                    }
                    if showsSlot && beforeID == nil {
                        TaskDropPlaceholder(height: draggedTaskSize.height, theme: theme).padding(.bottom, 8)
                    }
                    if tasks.isEmpty && !showsSlot && (hasFilters || status != .all) {
                        Text("No matching tasks").font(Typo.sans(12)).foregroundStyle(theme.muted)
                            .frame(maxWidth: .infinity, minHeight: 34)
                    }
                    if !showsSlot {
                        Button { create(in: workflow) } label: {
                            Label("Add task", systemImage: "plus").font(Typo.sans(12, .medium)).foregroundStyle(theme.muted)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(11)
                                .background(tasks.isEmpty ? theme.surface : .clear, in: RoundedRectangle(cornerRadius: 7))
                                .hoverHighlight(theme)
                        }.buttonStyle(.flat).accessibilityLabel("Add task to \(workflow.label)")
                    }
                }.padding(4)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: beforeID)
                    .background(TaskDragAutoScroll(isDragging: draggedTaskID != nil)
                        .allowsHitTesting(false).accessibilityHidden(true))
            }
            .anchorPreference(key: TaskColumnViewportKey.self, value: .bounds) { $0 }
        }
        .padding(8).frame(width: width, height: max(180, height), alignment: .topLeading)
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
        Button { taskEdit = TaskPresentation(task: task, isNew: false) } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(task.ticketID).font(Typo.mono(11)).foregroundStyle(theme.muted)
                    Spacer()
                    if task.taskPriority != .none {
                        Label(task.taskPriority.label, systemImage: task.taskPriority.symbol)
                            .font(Typo.sans(11)).foregroundStyle(theme.accentDeep)
                    }
                }
                TaskTitle(task: task, theme: theme, font: Typo.sans(13, .medium), lineLimit: 3,
                          animateCompletion: completingTaskIDs.contains(task.id))
                if !task.summary.isEmpty {
                    Text(task.summary).font(Typo.sans(11.5)).foregroundStyle(theme.muted)
                        .lineLimit(2).multilineTextAlignment(.leading)
                }
                if let project = task.project, !project.isEmpty {
                    Label(project, systemImage: "square.stack").font(Typo.sans(11))
                        .foregroundStyle(theme.muted).lineLimit(1)
                }
                HStack(spacing: 6) {
                    statusIcon(store.status(for: task))
                    Text(task.lane.label).lineLimit(1).font(Typo.sans(11)).foregroundStyle(theme.muted)
                        .padding(.horizontal, 6).padding(.vertical, 3).background(theme.field).clipShape(RoundedRectangle(cornerRadius: 4))
                    Spacer(minLength: 0)
                    if let date = task.dueDate {
                        Label(date.formatted(.dateTime.month(.abbreviated).day()), systemImage: "calendar")
                            .font(Typo.sans(11)).foregroundStyle(!task.done && date < Calendar.current.startOfDay(for: Clock.now()) ? theme.clay : theme.muted)
                    }
                    if let estimate = task.estimate { Text("\(estimate) pts").font(Typo.sans(11)).foregroundStyle(theme.muted) }
                }
                let children = store.tasks.filter { $0.parentID == task.id }
                let blockers = store.tasks.filter { (task.blockedBy ?? []).contains($0.id) && !$0.done }
                if !children.isEmpty || !blockers.isEmpty {
                    HStack(spacing: 12) {
                        if !blockers.isEmpty {
                            Label("Blocked · \(blockers.count)", systemImage: "link").foregroundStyle(theme.clay)
                        }
                        if !children.isEmpty {
                            Label("\(children.filter(\.done).count)/\(children.count)", systemImage: "checklist").foregroundStyle(theme.muted)
                        }
                    }.font(Typo.sans(11))
                }
                if !(task.labels ?? []).isEmpty || task.assignee != nil {
                    HStack(spacing: 6) {
                        ForEach(Array((task.labels ?? []).prefix(2)), id: \.self) { label in
                            Text(label).lineLimit(1).padding(.horizontal, 6).padding(.vertical, 3)
                                .background(theme.accentSoft).clipShape(RoundedRectangle(cornerRadius: 4))
                        }
                        if (task.labels ?? []).count > 2 { Text("+\((task.labels ?? []).count - 2)") }
                        Spacer(minLength: 0)
                        if let assignee = task.assignee { Text(assignee).lineLimit(1) }
                    }.font(Typo.sans(11)).foregroundStyle(theme.muted)
                }
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.surface).clipShape(RoundedRectangle(cornerRadius: 8))
            .hoverHighlight(theme)
        }.buttonStyle(.flat)
            .overlay {
                TaskCardDragSource(taskID: task.id, onOpen: { taskEdit = TaskPresentation(task: task, isNew: false) },
                                   onDragChanged: { draggedTaskID = $0; if $0 == nil { boardDragHover = nil } },
                                   onLift: { draggedTaskSize = $0 })
                    .accessibilityHidden(true)
            }
            .contextMenu { taskActions(task) }.help("Open \(task.label)")
            .anchorPreference(key: TaskCardBoundsKey.self, value: .bounds) { [task.id: $0] }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(store.statuses) { workflow in
                    let tasks = visible.filter { store.status(for: $0).id == workflow.id }
                    if !tasks.isEmpty {
                        // Keep row identities scoped to their status group so
                        // moving a UUID refreshes its captured completion state.
                        LazyVStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 8) {
                                statusIcon(workflow)
                                Text(workflow.label).font(Typo.sans(12, .semibold)).foregroundStyle(theme.text)
                                Text("\(tasks.count)").font(Typo.sans(11.5)).monospacedDigit().foregroundStyle(theme.muted)
                            }.padding(.horizontal, 24).padding(.vertical, 12).background(theme.field)
                            ForEach(tasks) { task in
                                Button { taskEdit = TaskPresentation(task: task, isNew: false) } label: {
                                    HStack(spacing: 12) {
                                        statusIcon(store.status(for: task))
                                        Text(task.ticketID).font(Typo.mono(11)).foregroundStyle(theme.muted).frame(width: 72, alignment: .leading)
                                        VStack(alignment: .leading, spacing: 4) {
                                            TaskTitle(task: task, theme: theme, font: Typo.sans(13), lineLimit: 2,
                                                      animateCompletion: completingTaskIDs.contains(task.id))
                                            if let project = task.project { Text(project).font(Typo.sans(11)).foregroundStyle(theme.muted) }
                                        }
                                        if task.taskPriority != .none { Text(task.taskPriority.label).font(Typo.sans(11)).foregroundStyle(theme.accentDeep) }
                                        if let date = task.dueDate { Text(date, format: .dateTime.month(.abbreviated).day()).font(Typo.sans(11)).foregroundStyle(theme.muted) }
                                        Spacer(minLength: 12)
                                        Text(task.lane.label).lineLimit(1).font(Typo.sans(11)).foregroundStyle(theme.muted)
                                        Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(theme.muted)
                                    }
                                    .padding(.horizontal, 24).padding(.vertical, 13).hoverHighlight(theme, cornerRadius: 0)
                                    .overlay(alignment: .bottom) { Rectangle().fill(theme.lineSoft).frame(height: 1) }
                                }.buttonStyle(.flat)
                                    .overlay {
                                        TaskCardDragSource(taskID: task.id, onOpen: { taskEdit = TaskPresentation(task: task, isNew: false) },
                                                           onDragChanged: { draggedTaskID = $0 })
                                            .accessibilityHidden(true)
                                    }
                                    .contextMenu { taskActions(task) }
                                    .modifier(TaskInsertionTarget(taskID: task.id, draggedID: draggedTaskID, theme: theme) { id, after in
                                        place(id, beside: task, after: after)
                                    })
                            }
                        }
                    }
                }
                if visible.isEmpty {
                    Text(state.search.isEmpty ? "No tasks in this view. Add a task to get started." : "No matching tasks. Try another search or list.")
                        .font(Typo.sans(13)).foregroundStyle(theme.muted).padding(32)
                }
            }
        }
    }

    @ViewBuilder private func taskActions(_ task: TaskItem) -> some View {
        Button("Open task…") { taskEdit = TaskPresentation(task: task, isNew: false) }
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
        Button("Copy ticket ID") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(task.ticketID, forType: .string) }
        Menu("Move to list") {
            ForEach(store.lanes) { lane in Button(lane.label) { store.move(taskId: task.id, to: lane) }.disabled(task.lane == lane) }
        }
        Divider()
        Button("Delete task", role: .destructive) { delete(task) }
    }

    private func statusIcon(_ workflow: TaskBoardStatus) -> some View {
        Image(systemName: workflow.symbol).font(.system(size: 12))
            .foregroundStyle([.inProgress, .done].contains(workflow.category) ? theme.accentDeep : theme.muted)
    }
    private func place(_ id: UUID, beside task: TaskItem, after: Bool) {
        if store.placeTask(taskId: id, statusID: store.status(for: task).id, relativeTo: task.id,
                           after: after) { sort = .manual }
    }
    private func create(in workflow: TaskBoardStatus) {
        taskEdit = TaskPresentation(task: TaskItem(lane: selectedList ?? store.defaultLane,
                                                  done: workflow.category == .done, workflow: workflow.category, statusID: workflow.id,
                                                  priority: selectedPriority, project: selectedProject), isNew: true)
    }
    private func delete(_ task: TaskItem) {
        deletedTask = store.tasks.first { $0.id == task.id } ?? task
        store.deleteTask(id: task.id)
    }

    private var listNameField: some View {
        HStack(spacing: 12) {
            TextField("List name", text: Binding(get: { laneEdit?.text ?? "" }, set: { laneEdit?.text = $0 }))
                .textFieldStyle(.plain).focused($laneFieldFocused).onSubmit(commitLaneEdit).onExitCommand { laneEdit = nil }
            Button("Cancel") { laneEdit = nil }.buttonStyle(.flat)
            Button("Save", action: commitLaneEdit).buttonStyle(.flat).foregroundStyle(theme.accentDeep)
        }
        .font(Typo.sans(12.5)).foregroundStyle(theme.text).padding(14).background(theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 8)).onAppear { laneFieldFocused = true }
    }
    private func commitLaneEdit() {
        guard let edit = laneEdit, !edit.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if let lane = edit.lane { store.renameLane(lane, to: edit.text); selectedList = Lane(edit.text) }
        else if let lane = store.addLane(named: edit.text) { selectedList = lane }
        laneEdit = nil
    }
}

private struct LaneEdit { var lane: Lane?; var text: String }
private struct TaskPresentation: Identifiable {
    let task: TaskItem
    let isNew: Bool
    var id: UUID { task.id }
}
