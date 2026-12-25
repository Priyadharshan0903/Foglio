import Foundation

enum TaskWorkflow: String, Codable, CaseIterable, Identifiable {
    case backlog, todo, inProgress, done
    var id: String { rawValue }
    var label: String {
        switch self {
        case .backlog: "Backlog"
        case .todo: "To do"
        case .inProgress: "In progress"
        case .done: "Done"
        }
    }
    var symbol: Glyph {
        switch self {
        case .backlog: .circleDashed
        case .todo: .circleDot
        case .inProgress: .loading
        case .done: .circleCheck
        }
    }
}

enum TaskLayout: String { case board, list, timeline }

extension TaskItem {
    /// Old files had only `done`. A missing workflow becomes To do or Done.
    var workflowStatus: TaskWorkflow { done ? .done : (workflow == .done ? .todo : workflow ?? .todo) }

    mutating func place(in status: TaskBoardStatus) {
        statusID = status.id
        workflow = status.category
        done = status.category == .done
        completedAt = done ? (completedAt ?? Clock.now()) : nil
    }
}
