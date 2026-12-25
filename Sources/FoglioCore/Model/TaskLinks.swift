import Foundation

/// How two tasks are related. Each pair is stored once, on the task that is
/// blocked or is the duplicate, and read from both sides.
enum TaskLinkKind: String, CaseIterable, Identifiable {
    case blockedBy = "blocked_by", blocks, relatesTo = "relates_to", duplicates, duplicatedBy = "duplicated_by"
    var id: String { rawValue }
    var label: String {
        switch self {
        case .blockedBy: "Is blocked by"
        case .blocks: "Blocks"
        case .relatesTo: "Relates to"
        case .duplicates: "Duplicates"
        case .duplicatedBy: "Is duplicated by"
        }
    }
}

/// One task's links, as seen from that task.
struct TaskLinks: Equatable {
    private(set) var ids: [TaskLinkKind: Set<UUID>] = [:]

    init() {}
    init(of task: TaskItem, among tasks: [TaskItem]) {
        func others(_ path: KeyPath<TaskItem, [UUID]?>) -> Set<UUID> {
            Set(tasks.filter { $0.id != task.id && $0[keyPath: path]?.contains(task.id) == true }.map(\.id))
        }
        ids[.blockedBy] = Set(task.blockedBy ?? [])
        ids[.blocks] = others(\.blockedBy)
        ids[.relatesTo] = Set(task.relatedTo ?? []).union(others(\.relatedTo))
        ids[.duplicates] = Set(task.duplicateOf ?? [])
        ids[.duplicatedBy] = others(\.duplicateOf)
        ids = ids.filter { !$0.value.isEmpty }
    }

    subscript(kind: TaskLinkKind) -> Set<UUID> {
        get { ids[kind] ?? [] }
        set { ids[kind] = newValue.isEmpty ? nil : newValue }
    }
    var isEmpty: Bool { ids.isEmpty }
    /// Two tasks have one relation at most, so a new one replaces the old.
    mutating func set(_ kind: TaskLinkKind, _ id: UUID) {
        remove(id); self[kind].insert(id)
    }
    mutating func remove(_ id: UUID) {
        for kind in TaskLinkKind.allCases { self[kind].remove(id) }
    }

    /// Tasks this edit of `original` links a second time. A pair that already had
    /// two relations is left alone, so older data can still be edited.
    func linkedTwice(since original: TaskLinks) -> Set<UUID> {
        Set(ids.flatMap { kind, items in
            items.subtracting(original[kind]).filter { id in ids.contains { $0.key != kind && $0.value.contains(id) } }
        })
    }

    /// This edit of `original`, made to links that may have changed since.
    func rebased(from original: TaskLinks, onto current: TaskLinks) -> TaskLinks {
        var result = current
        for (kind, items) in original.ids { for id in items where !self[kind].contains(id) { result[kind].remove(id) } }
        for (kind, items) in ids { for id in items where !original[kind].contains(id) { result.set(kind, id) } }
        return result
    }

    /// Writes the links into `task` and returns the other tasks they change.
    /// Everything is checked first, so a refused link changes nothing.
    func apply(to task: inout TaskItem, among tasks: [TaskItem]) throws -> [TaskItem] {
        func sorted(_ ids: Set<UUID>) -> [UUID]? { ids.isEmpty ? nil : ids.sorted { $0.uuidString < $1.uuidString } }
        var draft = task
        // An empty list is how a cleared blocker has always been stored.
        draft.blockedBy = sorted(self[.blockedBy]) ?? (task.blockedBy == nil ? nil : [])
        draft.relatedTo = sorted(self[.relatesTo])
        draft.duplicateOf = sorted(self[.duplicates])

        let inverse = self[.blocks].union(self[.duplicatedBy])
        guard !inverse.contains(draft.id) else { throw TaskRelationError.selfReference }
        guard inverse.allSatisfy({ id in tasks.contains { $0.id == id } }) else { throw TaskRelationError.missingTask }
        var values = tasks.filter { $0.id != draft.id } + [draft], changed: [TaskItem] = []
        for index in values.indices where values[index].id != draft.id {
            var other = values[index]
            func toggle(_ path: WritableKeyPath<TaskItem, [UUID]?>, _ on: Bool) {
                guard (other[keyPath: path]?.contains(draft.id) == true) != on else { return }
                let rest = (other[keyPath: path] ?? []).filter { $0 != draft.id }
                other[keyPath: path] = on ? rest + [draft.id] : rest
            }
            toggle(\.blockedBy, self[.blocks].contains(other.id))
            toggle(\.duplicateOf, self[.duplicatedBy].contains(other.id))
            // The draft holds this link now, so the other side lets go of it.
            toggle(\.relatedTo, false)
            if other != values[index] { values[index] = other; changed.append(other) }
        }
        for item in [draft] + changed { try TaskRelations.validate(item, among: values) }
        task = draft
        return changed
    }
}
