import SwiftUI

enum BoardLayout {
    /// Lanes that fit share the width with the add button, if there is one, so it never
    /// makes the board scroll. With more lanes than fit, the view ends on a whole lane.
    static func laneWidth(in width: CGFloat, lanes: Int, gap: CGFloat, addButton: Bool = true) -> CGFloat {
        let least = Theme.scaled(236), count = CGFloat(lanes), button = addButton ? Theme.Size.control : -gap
        guard lanes > 0 else { return least }
        if width >= count * (least + gap) + button { return floor((width - gap * count - button) / count) }
        let fitting = max(1, floor((width + gap) / (least + gap)))
        return max(least, (width - gap * (fitting - 1)) / fitting)
    }
}

/// Lanes for each status. Grouping splits them into rows that share the lane
/// names and scroll together.
struct TaskBoard<Menu: View>: View {
    let state: AppState
    let store: Store
    /// Filtered, in display order.
    let tasks: [TaskItem]
    let filtered: Bool
    let completing: Set<UUID>
    let laneOptions: (TaskBoardStatus) -> [DropdownOption]
    let onCreate: (TaskBoardStatus) -> Void
    /// `nil` where columns cannot be added.
    let onAddLane: (() -> Void)?
    let onMoved: () -> Void
    let onError: (String?) -> Void
    /// The second argument is the cards in the same cell, which Move up and down stay within.
    @ViewBuilder let menu: (TaskItem, [TaskItem]) -> Menu
    @State private var draggedID: UUID?
    @State private var draggedSize = CGSize(width: 300, height: 120)
    @State private var hover: TaskBoardDragHover?
    @State private var hoveredLane: String?
    @State private var collapsed: Set<TaskGroup.Value> = []
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private var reduceMotion: Bool { Motion.isReduced(systemReduceMotion) }
    private let gap: CGFloat = 12
    /// Around the cards in a lane and between them.
    private let inset: CGFloat = 8

    var body: some View {
        GeometryReader { geometry in
            let width = BoardLayout.laneWidth(in: geometry.size.width - 2 * Theme.Size.gutter, lanes: store.statuses.count, gap: gap, addButton: onAddLane != nil)
            let height = max(180, geometry.size.height - 16)
            ScrollView(.horizontal) {
                Group {
                    if state.taskGrouping == .none { lanes(width: width, height: height) } else { rows(width: width, height: height + 16) }
                }
                .padding(.horizontal, Theme.Size.gutter)
                .background(TaskDragAutoScroll(isDragging: draggedID != nil, axis: .horizontal).allowsHitTesting(false).accessibilityHidden(true))
            }.scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        }
    }

    private func lanes(width: CGFloat, height: CGFloat) -> some View {
        HStack(alignment: .top, spacing: gap) {
            ForEach(store.statuses) { status in
                let tasks = tasks.filter { store.status(for: $0).id == status.id }
                VStack(alignment: .leading, spacing: 2) {
                    heading(status, count: tasks.count)
                    ScrollView {
                        LazyVStack(spacing: 0) { cards(tasks, status: status, group: nil) }
                            .modifier(cardMotion(tasks, status: status, group: nil))
                            .background(TaskDragAutoScroll(isDragging: draggedID != nil).allowsHitTesting(false).accessibilityHidden(true))
                    }.anchorPreference(key: TaskColumnViewportKey.self, value: .bounds) { $0 }
                }
                .padding(.horizontal, inset).frame(width: width, height: height, alignment: .topLeading)
                .background { laneShape(status) }
                .onHover { point(at: status, inside: $0) }
                .modifier(target(tasks, status: status, group: nil))
            }
            addLane
        }
    }

    private func rows(width: CGFloat, height: CGFloat) -> some View {
        let groups = state.taskGrouping.groups(of: tasks, among: store.manuallyOrderedTasks)
        let rowTasks = groups.flatMap(\.tasks)
        let span = CGFloat(store.statuses.count) * (width + gap) - gap
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: gap) {
                ForEach(store.statuses) { status in
                    heading(status, count: rowTasks.filter { store.status(for: $0).id == status.id }.count)
                        .padding(.horizontal, inset).frame(width: width).background { laneShape(status) }
                        .onHover { point(at: status, inside: $0) }
                }
                addLane
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(groups) { group in
                        TaskGroupHeading(group: group, store: store, open: !collapsed.contains(group.value),
                                         toggle: { Motion.perform { collapsed.toggle(group.value) } }, onOpen: { state.openTask($0) })
                            .frame(width: span, alignment: .leading)
                        if !collapsed.contains(group.value) {
                            HStack(alignment: .top, spacing: gap) {
                                ForEach(store.statuses) { status in cell(group, status, width: width) }
                            }.fixedSize(horizontal: false, vertical: true).padding(.bottom, 8).transition(.opacity)
                        }
                    }
                    if groups.isEmpty { Text(filtered ? "No matching tasks" : "No tasks yet").font(Theme.font(.body)).foregroundStyle(theme.muted).padding(8) }
                }.padding(.bottom, 16)
                    .background(TaskDragAutoScroll(isDragging: draggedID != nil).allowsHitTesting(false).accessibilityHidden(true))
            }
        }.frame(height: height, alignment: .top)
    }

    private func cell(_ group: TaskGroup, _ status: TaskBoardStatus, width: CGFloat) -> some View {
        let tasks = group.tasks.filter { store.status(for: $0).id == status.id }
        return VStack(spacing: 0) { cards(tasks, status: status, group: group.value) }
            .modifier(cardMotion(tasks, status: status, group: group.value))
            .padding(.top, inset).padding(.horizontal, inset)
            .frame(width: width, alignment: .top).frame(minHeight: Theme.scaled(48), maxHeight: .infinity, alignment: .top)
            .background { laneShape(status) }
            .modifier(target(tasks, status: status, group: group.value))
    }

    // MARK: - Lane parts

    private func laneShape(_ status: TaskBoardStatus) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.card)
        return shape.fill(status.vivid(theme).opacity(state.appearance.laneTint * 0.3)).background(theme.lane, in: shape)
    }

    private func heading(_ status: TaskBoardStatus, count: Int) -> some View {
        LaneHeading(status: status, count: count) {
            HStack(spacing: 0) {
                let options = laneOptions(status)
                if !options.isEmpty {
                    ThemedDropdown(title: "\(status.label) column options", theme: theme, symbol: .ellipsis, placeholder: true,
                                   concealed: hoveredLane != status.id, options: options)
                }
                Button { onCreate(status) } label: {
                    GlyphIcon(.plus).foregroundStyle(theme.muted).iconButtonFrame().hoverHighlight(theme, cornerRadius: Theme.Radius.small)
                }.buttonStyle(.flat).help("Add task to \(status.label)").accessibilityLabel("Add task to \(status.label)")
            }
        }
    }

    private func point(at status: TaskBoardStatus, inside: Bool) {
        if inside { hoveredLane = status.id } else if hoveredLane == status.id { hoveredLane = nil }
    }

    @ViewBuilder private var addLane: some View {
        if let onAddLane {
            Button(action: onAddLane) {
                GlyphIcon(.plus).foregroundStyle(theme.muted).iconButtonFrame()
                    .background(theme.lane, in: RoundedRectangle(cornerRadius: Theme.Radius.small)).hoverHighlight(theme, cornerRadius: Theme.Radius.small)
            }.buttonStyle(.flat).help("Add a column").accessibilityLabel("Add a column")
        }
    }

    // MARK: - Cards and dragging

    /// Where a dragged card would land: nil in other lanes, and an empty anchor
    /// at the end of this one.
    private func slot(_ tasks: [TaskItem], status: TaskBoardStatus, group: TaskGroup.Value?) -> (shown: Bool, before: UUID?) {
        guard let draggedID else { return (false, nil) }
        let ids = tasks.map(\.id), peers = ids.filter { $0 != draggedID }
        guard hover.map({ $0.statusID == status.id && $0.group == group }) ?? ids.contains(draggedID) else { return (false, nil) }
        let index = TaskLaneDragLayout.index(taskIDs: ids, sourceID: draggedID, placement: hover?.placement, restoringSource: hover == nil)
        return (true, index < peers.count ? peers[index] : nil)
    }

    @ViewBuilder private func cards(_ tasks: [TaskItem], status: TaskBoardStatus, group: TaskGroup.Value?) -> some View {
        let slot = slot(tasks, status: status, group: group)
        ForEach(tasks) { task in
            if slot.shown && task.id == slot.before {
                TaskDropPlaceholder(height: draggedSize.height, theme: theme).padding(.bottom, inset)
            }
            // Keep the native drag source mounted until AppKit ends its session,
            // but remove its occupied space immediately.
            card(task, peers: tasks).frame(height: task.id == draggedID ? 0 : nil)
                .opacity(task.id == draggedID ? 0 : 1).clipped()
                .padding(.bottom, task.id == draggedID ? 0 : inset)
                .transition(.scale(scale: 0.96).combined(with: .opacity))
        }
        if slot.shown && slot.before == nil {
            TaskDropPlaceholder(height: draggedSize.height, theme: theme).padding(.bottom, inset)
        }
        if tasks.isEmpty && !slot.shown && filtered && group == nil {
            Text("No matching tasks").font(Theme.font(.label)).foregroundStyle(theme.muted).frame(maxWidth: .infinity, minHeight: 34)
        }
    }

    /// Drops already land in place, so only other changes animate.
    private func cardMotion(_ tasks: [TaskItem], status: TaskBoardStatus, group: TaskGroup.Value?) -> TaskCardMotion {
        TaskCardMotion(slot: slot(tasks, status: status, group: group).before, ids: tasks.map(\.id), reduce: reduceMotion, dragging: draggedID != nil)
    }

    private func target(_ tasks: [TaskItem], status: TaskBoardStatus, group: TaskGroup.Value?) -> TaskColumnDropTarget {
        let ids = tasks.map(\.id)
        return TaskColumnDropTarget(taskIDs: ids, draggedID: draggedID, theme: theme, onDrop: { id, placement in
            let error = store.failure { try store.moveCard(id, to: status.id, group: group, relativeTo: placement?.anchorID, after: placement?.after ?? false) }
            onError(error)
            if error == nil { onMoved() }
        }, onHover: { placement in
            guard let draggedID else { return }
            let index = TaskLaneDragLayout.index(taskIDs: ids, sourceID: draggedID, placement: placement)
            let next = TaskBoardDragHover(statusID: status.id, group: group,
                                          placement: TaskLaneDragLayout.placement(at: index, taskIDs: ids, sourceID: draggedID))
            if hover != next { hover = next }
        }, onExit: {
            if hover?.statusID == status.id, hover?.group == group { hover = nil }
        })
    }

    private func card(_ task: TaskItem, peers: [TaskItem]) -> some View {
        Button { state.openTask(task) } label: {
            TaskCard(task: task, store: store, showsProject: state.taskProject == nil, shadows: state.appearance.shadows,
                     animateCompletion: completing.contains(task.id))
        }.buttonStyle(.flat)
            .overlay {
                TaskCardDragSource(taskID: task.id, onOpen: { state.openTask(task) },
                                   onDragChanged: { draggedID = $0; if $0 == nil { hover = nil } },
                                   onLift: { draggedSize = $0 })
                    .accessibilityHidden(true)
            }
            .contextMenu { menu(task, peers) }.help("Open \(task.label)")
            .anchorPreference(key: TaskCardBoundsKey.self, value: .bounds) { [task.id: $0] }
    }
}

private struct TaskCardMotion: ViewModifier {
    let slot: UUID?
    let ids: [UUID]
    let reduce: Bool
    let dragging: Bool
    func body(content: Content) -> some View {
        content.animation(reduce ? nil : .easeInOut(duration: 0.16), value: slot)
            .animation(reduce || dragging ? nil : Motion.move, value: ids)
    }
}

/// The name of a board row. A story's name opens it.
private struct TaskGroupHeading: View {
    let group: TaskGroup
    let store: Store
    let open: Bool
    let toggle: () -> Void
    let onOpen: (TaskItem) -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            Button(action: toggle) {
                HStack(spacing: 8) {
                    GlyphIcon(.chevronDown, .small).foregroundStyle(theme.muted).rotationEffect(.degrees(open ? 0 : -90))
                    if story == nil { mark; title }
                }.padding(.horizontal, 6).frame(height: Theme.Size.control).contentShape(Rectangle()).hoverHighlight(theme, cornerRadius: Theme.Radius.small)
            }.buttonStyle(.flat).help(open ? "Collapse" : "Expand").accessibilityLabel("\(open ? "Collapse" : "Expand") \(name)")
            if let story {
                Button { onOpen(story) } label: {
                    HStack(spacing: 8) {
                        mark
                        Text(story.ticketID).font(Theme.font(.label, .medium)).monospacedDigit().foregroundStyle(theme.accentDeep)
                        title
                    }.padding(.horizontal, 6).frame(height: Theme.Size.control).hoverHighlight(theme, cornerRadius: Theme.Radius.small)
                }.buttonStyle(.flat).padding(.leading, -8).help("Open \(name)")
                let status = store.status(for: story)
                TaskChip(text: status.name, color: status.color(theme))
            }
            Text("\(group.tasks.count)").font(Theme.font(.label)).monospacedDigit().foregroundStyle(theme.muted)
                .accessibilityLabel(group.tasks.count == 1 ? "1 task" : "\(group.tasks.count) tasks")
        }.accessibilityElement(children: .contain)
    }

    private var story: TaskItem? {
        guard case .story(let id?) = group.value else { return nil }
        return store.tasks.first { $0.id == id }
    }
    private var name: String {
        switch group.value {
        case .person(let person): store.label(of: person)
        case .priority(let priority): priority.label
        case .story: story?.label ?? "Everything else"
        }
    }
    private var title: some View {
        Text(name).font(Theme.font(.body, .medium)).foregroundStyle(theme.text).lineLimit(1)
    }
    @ViewBuilder private var mark: some View {
        switch group.value {
        case .person(let person): if person != .nobody { AssigneeMark(name: store.name(of: person), size: Theme.scaled(22)) }
        case .priority(let priority): if priority != .none { PriorityMark(priority: priority) }
        case .story: if let story { TypeMark(kind: story.kind) }
        }
    }
}
