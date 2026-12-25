import Foundation

/// What kind of work a task is. Tasks saved before types existed are tasks.
enum TaskType: String, Codable, CaseIterable, Identifiable {
    case story, task, bug
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

/// What a task is called on screen. A task or bug under a story is a
/// subtask or sub-bug. This follows from the stored type and parent, so it stays
/// right when a parent is deleted, and older libraries need no change.
enum TaskKind: String, CaseIterable, Identifiable {
    case story, task, bug, subtask, subBug = "sub_bug"
    var id: String { rawValue }
    var label: String {
        switch self {
        case .story: "Story"
        case .task: "Task"
        case .bug: "Bug"
        case .subtask: "Subtask"
        case .subBug: "Sub-bug"
        }
    }
    /// Only these have a parent. Other tasks are linked instead.
    var isSubItem: Bool { self == .subtask || self == .subBug }
    var type: TaskType {
        switch self {
        case .story: .story
        case .task, .subtask: .task
        case .bug, .subBug: .bug
        }
    }
    init(_ type: TaskType, hasParent: Bool) {
        self = switch type {
        case .story: .story
        case .task: hasParent ? .subtask : .task
        case .bug: hasParent ? .subBug : .bug
        }
    }
    static func choices(subItems: Bool) -> [TaskKind] { allCases.filter { $0.isSubItem == subItems } }
}

extension TaskItem {
    var kind: TaskKind { TaskKind(taskType, hasParent: parentID != nil) }
    /// Only stories can be split up, one level deep.
    var takesSubItems: Bool { taskType == .story && parentID == nil }
}
