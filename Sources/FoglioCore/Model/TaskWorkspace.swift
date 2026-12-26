import Foundation

/// Names can change without changing a task's column identity. Categories
/// retain completion semantics independently of the visible status name.
struct TaskBoardStatus: Codable, Equatable, Identifiable {
    let id: String
    var name: String
    let category: TaskWorkflow
    /// "#rrggbb" from a team's server. Absent means the category's color.
    var color: String?
    var label: String { name }
    var symbol: Glyph { category.symbol }
    /// Older files and clients rely on these four, so they can be renamed but not deleted.
    var isBuiltIn: Bool { Self.starters.contains { $0.id == id } }
    static let starters: [TaskBoardStatus] = TaskWorkflow.personal.map {
        TaskBoardStatus(id: $0.builtInID, name: $0.label, category: $0)
    }
}

struct TaskWorkspace: Codable, Equatable {
    var statuses: [TaskBoardStatus] = TaskBoardStatus.starters
    var lastTicketNumber: Int = 0
    /// Absent in older libraries. UUID order is shared by board, list, and MCP.
    var taskOrder: [UUID]?
    /// Attachment paths by project name. Absent until a logo is chosen.
    var projectLogos: [String: String]?
    /// Team tasks deleted on this Mac that the server still has. Written before the
    /// task goes, so a missing task alone never counts as a delete.
    var deletedTasks: [UUID]?
}

enum TaskWorkspaceError: LocalizedError {
    case invalidName, duplicateName, tooManyStatuses, missingStatus, invalidPosition, builtInStatus, unknownCategory, teamStatuses
    var errorDescription: String? {
        switch self {
        case .invalidName: "Use a status name with 1–80 characters on a single line."
        case .duplicateName: "A status with this name already exists."
        case .tooManyStatuses: "You can have up to 20 statuses."
        case .missingStatus: "This status no longer exists."
        case .invalidPosition: "Choose a position within the status list."
        case .builtInStatus: "Built-in statuses can be renamed, but not deleted."
        case .unknownCategory: "Choose Backlog, To do, In progress or Done."
        case .teamStatuses: "Only owners and admins can change this team’s statuses."
        }
    }
}

enum TaskSort: String, CaseIterable, Identifiable {
    case manual, newest, oldest, priority, dueDate
    var id: String { rawValue }
    var label: String {
        switch self {
        case .manual: "Manual order"
        case .newest: "Newest first"
        case .oldest: "Oldest first"
        case .priority: "Priority"
        case .dueDate: "Due date"
        }
    }
    func ordered(_ tasks: [TaskItem]) -> [TaskItem] {
        if self == .manual { return tasks }
        return tasks.sorted { a, b in
            switch self {
            case .priority:
                let left = a.taskPriority == .none ? 5 : a.taskPriority.rawValue
                let right = b.taskPriority == .none ? 5 : b.taskPriority.rawValue
                if left != right { return left < right }
            case .dueDate:
                if a.dueDate != b.dueDate { return (a.dueDate ?? .distantFuture) < (b.dueDate ?? .distantFuture) }
            case .oldest:
                if a.createdAt != b.createdAt { return a.createdAt < b.createdAt }
            case .manual, .newest: break
            }
            if a.createdAt != b.createdAt { return a.createdAt > b.createdAt }
            return a.id.uuidString < b.id.uuidString
        }
    }
}
