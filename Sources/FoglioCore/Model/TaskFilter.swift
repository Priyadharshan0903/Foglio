import Foundation

/// What the Tasks page is narrowed to. Choices of one kind widen each other,
/// and different kinds narrow each other: (Mira or Jonah) and (bug or sub-bug).
struct TaskFilter: Equatable {
    var people: Set<Assignee> = []
    /// Keeps each story together with its sub-items.
    var stories: Set<UUID> = []
    var kinds: Set<TaskKind> = []
    var priorities: Set<TaskPriority> = []
    var cycles: Set<UUID> = []
    var list: Lane?

    var isEmpty: Bool { self == TaskFilter() }

    func matches(_ task: TaskItem) -> Bool {
        (people.isEmpty || people.contains(task.assignedTo))
            && (stories.isEmpty || stories.contains(task.id) || task.parentID.map(stories.contains) == true)
            && (kinds.isEmpty || kinds.contains(task.kind))
            && (priorities.isEmpty || priorities.contains(task.taskPriority))
            && (cycles.isEmpty || task.cycleID.map(cycles.contains) == true)
            && (list == nil || task.lane == list)
    }

    /// Drops the people, stories and cycles that are not offered any more, as they could not be unticked.
    mutating func prune(to tasks: [TaskItem], cycles known: [TeamCycle] = []) {
        cycles.formIntersection(Set(known.map(\.id)))
        people.formIntersection(Set(Self.people(in: tasks)))
        stories.formIntersection(Set(tasks.filter { $0.kind == .story }.map(\.id)))
    }

    /// The people in these tasks, busiest first, then unassigned if there are any.
    static func people(in tasks: [TaskItem]) -> [Assignee] {
        let counts = Dictionary(tasks.map { ($0.assignedTo, 1) }, uniquingKeysWith: +), named = byName(in: tasks)
        return named.filter { $0 != .nobody }.enumerated().sorted { a, b in
            counts[a.element] == counts[b.element] ? a.offset < b.offset : counts[a.element]! > counts[b.element]!
        }.map(\.element) + named.filter { $0 == .nobody }
    }

    /// The people in these tasks in the order of their names, then unassigned if there are any.
    static func byName(in tasks: [TaskItem]) -> [Assignee] {
        let names = Dictionary(tasks.map { ($0.assignedTo, $0.assignee ?? "") }) { first, _ in first }
        return names.keys.sorted { a, b in
            if a == .nobody || b == .nobody { return b == .nobody && a != b }
            let order = names[a]!.localizedStandardCompare(names[b]!)
            return order == .orderedSame ? "\(a)" < "\(b)" : order == .orderedAscending
        }
    }
}

extension Set {
    mutating func toggle(_ member: Element) { if remove(member) == nil { insert(member) } }
    /// Its only member, for giving a new task the value being shown.
    var single: Element? { count == 1 ? first : nil }
}
