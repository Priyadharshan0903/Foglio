import Foundation

/// What kind of work a task is. Tasks saved before types existed are tasks.
enum TaskType: String, Codable, CaseIterable, Identifiable {
    case story, task, bug
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}
