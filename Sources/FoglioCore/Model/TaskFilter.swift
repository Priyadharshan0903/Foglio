import Foundation

/// What the Tasks page is narrowed to. Choices of one kind widen each other,
/// and different kinds narrow each other: (Mira or Jonah) and (bug or sub-bug).
struct TaskFilter: Equatable {
    /// An empty name stands for unassigned tasks.
    var people: Set<String> = []
    /// Keeps each story together with its sub-items.
    var stories: Set<UUID> = []
    var kinds: Set<TaskKind> = []
    var priorities: Set<TaskPriority> = []
    var list: Lane?

    var isEmpty: Bool { self == TaskFilter() }

    func matches(_ task: TaskItem) -> Bool {
        (people.isEmpty || people.contains(task.assignee ?? ""))
            && (stories.isEmpty || stories.contains(task.id) || task.parentID.map(stories.contains) == true)
            && (kinds.isEmpty || kinds.contains(task.kind))
            && (priorities.isEmpty || priorities.contains(task.taskPriority))
            && (list == nil || task.lane == list)
    }

    /// Drops the people and stories no task offers any more, as they could not be unticked.
    mutating func prune(to tasks: [TaskItem]) {
        people.formIntersection(Set(Self.people(in: tasks)))
        stories.formIntersection(Set(tasks.filter { $0.kind == .story }.map(\.id)))
    }

    /// The people in these tasks, busiest first, then unassigned if there are any.
    static func people(in tasks: [TaskItem]) -> [String] {
        let counts = Dictionary(tasks.map { ($0.assignee ?? "", 1) }, uniquingKeysWith: +)
        let names = counts.keys.filter { !$0.isEmpty }.sorted {
            counts[$0] == counts[$1] ? $0.localizedStandardCompare($1) == .orderedAscending : counts[$0]! > counts[$1]!
        }
        return names + (counts[""] == nil ? [] : [""])
    }
}

extension Set {
    mutating func toggle(_ member: Element) { if remove(member) == nil { insert(member) } }
    /// Its only member, for giving a new task the value being shown.
    var single: Element? { count == 1 ? first : nil }
}
