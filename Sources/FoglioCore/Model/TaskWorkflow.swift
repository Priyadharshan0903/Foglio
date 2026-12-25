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
    var symbol: Lucide {
        switch self {
        case .backlog: .circleDashed
        case .todo: .circle
        case .inProgress: .circleDot
        case .done: .circleCheck
        }
    }
}

enum TaskLayout: String { case board, list, timeline }

extension TaskItem {
    /// Old files had only `done`. A missing workflow becomes To do or Done.
    var workflowStatus: TaskWorkflow { done ? .done : (workflow == .done ? .todo : workflow ?? .todo) }
}
