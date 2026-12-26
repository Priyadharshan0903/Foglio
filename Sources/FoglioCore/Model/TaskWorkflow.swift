import Foundation

enum TaskWorkflow: String, Codable, CaseIterable, Identifiable {
    case backlog, todo, inProgress, done, canceled
    /// What a status added on this Mac can be. Only a team's server has canceled ones.
    static let personal: [TaskWorkflow] = [.backlog, .todo, .inProgress, .done]
    var isClosed: Bool { self == .done || self == .canceled }
    /// The built-in status for this kind of work, which every library has.
    var builtInID: String {
        switch self {
        case .inProgress: "in_progress"
        case .canceled: Self.done.rawValue
        default: rawValue
        }
    }
    var id: String { rawValue }
    var label: String {
        switch self {
        case .backlog: "Backlog"
        case .todo: "To do"
        case .inProgress: "In progress"
        case .done: "Done"
        case .canceled: "Canceled"
        }
    }
    var symbol: Glyph {
        switch self {
        case .backlog: .circleDashed
        case .todo: .circleDot
        case .inProgress: .loading
        case .done: .circleCheck
        case .canceled: .x
        }
    }
}

enum TaskLayout: String { case board, list, timeline }

extension TaskItem {
    /// Old files had only `done`. A missing workflow becomes To do or Done.
    var workflowStatus: TaskWorkflow {
        if done { return workflow == .canceled ? .canceled : .done }
        return workflow.flatMap { $0.isClosed ? nil : $0 } ?? .todo
    }

    /// Keeps a status whose column has not loaded. The task stays where it shows, unless
    /// the server says that it was completed or reopened.
    mutating func wait(for id: String, completedAt: Date?) {
        statusID = id
        workflow = completedAt == nil ? (workflowStatus == .done ? .todo : workflowStatus) : .done
        done = workflow?.isClosed == true
        self.completedAt = completedAt
    }

    mutating func place(in status: TaskBoardStatus) {
        statusID = status.id
        workflow = status.category
        done = status.category.isClosed
        completedAt = status.category == .done ? (completedAt ?? Clock.now()) : nil
    }
}
