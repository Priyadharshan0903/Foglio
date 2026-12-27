import Foundation

/// How the board is split into rows.
enum TaskGrouping: String, CaseIterable, Identifiable {
    case none, assignee, story, priority
    var id: String { rawValue }
    var label: String {
        switch self {
        case .none: "None"
        case .assignee: "Assignee"
        case .story: "Story"
        case .priority: "Priority"
        }
    }

    /// Only rows with tasks. With stories, a story whose sub-items are shown is
    /// the row itself, and everything outside such a story comes last.
    func groups(of tasks: [TaskItem], among all: [TaskItem]) -> [TaskGroup] {
        func group(_ value: TaskGroup.Value, _ include: (TaskItem) -> Bool) -> TaskGroup? {
            let found = tasks.filter(include)
            return found.isEmpty ? nil : TaskGroup(value: value, tasks: found)
        }
        switch self {
        case .none: return []
        case .assignee:
            return TaskFilter.byName(in: tasks).compactMap { person in group(.person(person)) { $0.assignedTo == person } }
        case .priority:
            return [.urgent, .high, .normal, .low, .none].compactMap { priority in group(.priority(priority)) { $0.taskPriority == priority } }
        case .story:
            let parents = Set(tasks.compactMap(\.parentID)), stories = all.filter { parents.contains($0.id) }
            let shown = Set(stories.map(\.id))
            return stories.compactMap { story in group(.story(story.id)) { $0.parentID == story.id } }
                + [group(.story(nil)) { !shown.contains($0.id) && $0.parentID.map(shown.contains) != true }].compactMap { $0 }
        }
    }
}

struct TaskGroup: Identifiable, Equatable {
    enum Value: Hashable {
        case person(Assignee), priority(TaskPriority)
        /// Nil for tasks outside a story.
        case story(UUID?)
    }
    let value: Value
    let tasks: [TaskItem]
    var id: Value { value }
}

extension TaskGroup.Value {
    /// Gives a task the value of the row it was dropped in.
    @MainActor func apply(to task: inout TaskItem, in store: Store) {
        switch self {
        case .person(let person): if task.assignedTo != person { store.assign(person, to: &task) }
        case .priority(let priority): if task.taskPriority != priority { task.priority = priority }
        case .story(let id): task.parentID = id
        }
    }
}

extension Store {
    /// Moves a card to a status, a place in it and, on a grouped board, a row.
    /// Everything is checked first, so a refused move changes nothing.
    func moveCard(_ id: UUID, to statusID: String, group: TaskGroup.Value?, relativeTo anchorID: UUID?, after: Bool) throws {
        guard let task = tasks.first(where: { $0.id == id }) else { throw TaskRelationError.missingTask }
        var updated = task
        group?.apply(to: &updated, in: self)
        guard updated.assignedTo == task.assignedTo || canAssign(updated.assignedTo) else { throw TaskRelationError.notOnTeam }
        if updated.parentID != task.parentID { try TaskRelations.validateParent(of: updated, among: tasks) }
        guard placeTask(taskId: id, statusID: statusID, relativeTo: anchorID, after: after) else { return }
        guard updated != task, var moved = tasks.first(where: { $0.id == id }) else { return }
        group?.apply(to: &moved, in: self)
        update(moved)
    }
}
