import Foundation

enum TaskRelationError: LocalizedError {
    case missingTask, selfReference, cycle, storyParent, notAParent, hasSubItems, notOnTeam
    var errorDescription: String? {
        switch self {
        case .missingTask: "A related task no longer exists."
        case .selfReference: "A task cannot be linked to itself."
        case .storyParent: "A story has no parent. Link it to the other task instead."
        case .notAParent: "Only a story can have sub-items."
        case .hasSubItems: "This has sub-items, so it must be a story without a parent. Move them to another story first."
        case .notOnTeam: "Choose an assignee from this team."
        case .cycle: "This relation would create a circular task hierarchy or dependency."
        }
    }
}

enum TaskRelations {
    /// For a type or parent that is being set now. Older libraries can hold
    /// other combinations, and those must stay editable, so `validate` accepts them.
    static func validateParent(of draft: TaskItem, among tasks: [TaskItem]) throws {
        guard draft.taskType != .story || draft.parentID == nil else { throw TaskRelationError.storyParent }
        guard draft.takesSubItems || !tasks.contains(where: { $0.parentID == draft.id }) else { throw TaskRelationError.hasSubItems }
        guard let id = draft.parentID else { return }
        guard let parent = tasks.first(where: { $0.id == id }) else { throw TaskRelationError.missingTask }
        guard parent.takesSubItems else { throw TaskRelationError.notAParent }
    }

    static func validate(_ draft: TaskItem, among tasks: [TaskItem]) throws {
        let related = (draft.blockedBy ?? []) + (draft.relatedTo ?? []) + (draft.duplicateOf ?? []) + (draft.parentID.map { [$0] } ?? [])
        guard !related.contains(draft.id) else { throw TaskRelationError.selfReference }
        guard related.allSatisfy({ id in tasks.contains { $0.id == id } }) else { throw TaskRelationError.missingTask }
        let values = tasks.filter { $0.id != draft.id } + [draft]
        let byID = Dictionary(values.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func reachesSelf(_ id: UUID, parents: Bool, visited: inout Set<UUID>) -> Bool {
            if id == draft.id { return true }
            guard visited.insert(id).inserted, let task = byID[id] else { return false }
            let links = parents ? (task.parentID.map { [$0] } ?? []) : (task.blockedBy ?? [])
            return links.contains { reachesSelf($0, parents: parents, visited: &visited) }
        }
        for parents in [true, false] {
            var visited = Set<UUID>()
            let links = parents ? (draft.parentID.map { [$0] } ?? []) : (draft.blockedBy ?? [])
            if links.contains(where: { reachesSelf($0, parents: parents, visited: &visited) }) { throw TaskRelationError.cycle }
        }
    }
}
