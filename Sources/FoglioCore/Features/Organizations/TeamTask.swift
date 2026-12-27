#if FOGLIO_DEV
import Foundation

/// Empty when it is absent, as in files and from servers that are older than the list.
@propertyWrapper
struct IDList: Codable, Equatable {
    var wrappedValue: [UUID] = []
    init(wrappedValue: [UUID]) { self.wrappedValue = wrappedValue }
    init(from decoder: Decoder) throws { wrappedValue = try decoder.singleValueContainer().decode([UUID].self) }
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(wrappedValue)
    }
}

extension KeyedDecodingContainer {
    func decode(_ type: IDList.Type, forKey key: Key) throws -> IDList { try decodeIfPresent(type, forKey: key) ?? IDList(wrappedValue: []) }
}

/// The task fields that teammates share. Lanes, attachments and a typed assignee have no
/// place on the server and stay on this Mac.
struct TeamTaskFields: Codable, Equatable {
    var title: String
    var description: String
    var statusId: String
    var rank: String
    var type: TaskType
    var priority: Int
    /// Absent in files from before people could be assigned.
    var assigneeId: UUID?
    var project: String?
    var labels: [String]
    /// Absent in files from before cycles.
    var cycleId: UUID?
    var dueOn: CalendarDay?
    /// Only read, from files and servers that do not know `dueOn` yet.
    private var dueAt: Date?
    var estimate: Int?
    var parentId: UUID?
    @IDList var blockedBy: [UUID]
    @IDList var relatesTo: [UUID]
    @IDList var duplicates: [UUID]

    /// `confirmed` is the status the server last gave the task. Until this Mac has loaded that status, the
    /// task shows in another column, which nobody chose and which must not be sent.
    @MainActor
    init(_ task: TaskItem, rank: String, in store: Store, known: Set<UUID>, confirmed: String?) {
        let waits = task.statusID != nil && task.statusID == confirmed && !store.statuses.contains { $0.id == confirmed }
        title = task.label
        description = task.meta
        statusId = (waits ? confirmed : nil) ?? store.status(for: task).id
        self.rank = rank
        type = task.taskType
        priority = task.taskPriority.rawValue
        assigneeId = task.assigneeID
        project = task.project.flatMap { $0.isEmpty ? nil : $0 }
        labels = task.labels ?? []
        cycleId = task.cycleID
        dueOn = task.dueDate.map { CalendarDay($0) }
        estimate = task.estimate
        parentId = task.parentID.flatMap { known.contains($0) ? $0 : nil }
        func links(_ ids: [UUID]?) -> [UUID] {
            Set(ids ?? []).filter { known.contains($0) && $0 != task.id }.sorted { $0.uuidString < $1.uuidString }
        }
        blockedBy = links(task.blockedBy)
        relatesTo = links(task.relatedTo)
        duplicates = links(task.duplicateOf)
    }

    /// Every kind of link, by its name on the server.
    static var links: [(String, WritableKeyPath<TeamTaskFields, [UUID]>)] {
        [("blockedBy", \.blockedBy), ("relatesTo", \.relatesTo), ("duplicates", \.duplicates)]
    }

    /// The server hides links to a task in the trash and shows them again when it is restored,
    /// so their absence here is not an edit.
    func withoutLinks(to deleted: Set<UUID>) -> TeamTaskFields {
        var result = self
        if let parentId, deleted.contains(parentId) { result.parentId = nil }
        for (_, path) in Self.links { result[keyPath: path].removeAll(where: deleted.contains) }
        return result
    }

    /// Before `dueOn`, the moment in the library was shared, so its day here is the one that was meant.
    mutating func settleDueDay() {
        dueOn = dueOn ?? dueAt.map { CalendarDay($0) }
        dueAt = nil
    }

    /// The JSON fields that differ from `base`, with null for a cleared value.
    func changes(from base: TeamTaskFields?) -> [String: Any] {
        var json: [String: Any] = [:]
        func add<T: Equatable>(_ key: String, _ path: KeyPath<TeamTaskFields, T>, _ encode: (T) -> Any?) {
            if base?[keyPath: path] != self[keyPath: path] { json[key] = encode(self[keyPath: path]) ?? NSNull() }
        }
        add("title", \.title) { $0 }
        add("description", \.description) { $0 }
        add("statusId", \.statusId) { $0 }
        add("rank", \.rank) { $0 }
        add("type", \.type) { $0.rawValue }
        add("priority", \.priority) { $0 }
        add("assigneeId", \.assigneeId) { $0?.uuidString }
        add("project", \.project) { $0 }
        add("labels", \.labels) { $0 }
        add("cycleId", \.cycleId) { $0?.uuidString }
        add("dueOn", \.dueOn) { $0?.text }
        add("estimate", \.estimate) { $0 }
        add("parentId", \.parentId) { $0?.uuidString }
        for (key, path) in Self.links { add(key, path) { $0.map(\.uuidString) } }
        return json
    }

    /// Fields changed on this Mac stay. Everything else takes the server's value.
    func merged(with server: TeamTaskFields, base: TeamTaskFields) -> TeamTaskFields {
        var result = self
        func take<T: Equatable>(_ path: WritableKeyPath<TeamTaskFields, T>) {
            if self[keyPath: path] == base[keyPath: path] { result[keyPath: path] = server[keyPath: path] }
        }
        take(\.title); take(\.description); take(\.statusId); take(\.rank); take(\.type); take(\.priority)
        take(\.assigneeId); take(\.project); take(\.cycleId); take(\.dueOn); take(\.estimate); take(\.parentId)
        result.labels = Self.merged(labels, with: server.labels, base: base.labels)
        for (_, path) in Self.links { result[keyPath: path] = Self.merged(self[keyPath: path], with: server[keyPath: path], base: base[keyPath: path]) }
        return result
    }

    /// Two people can add to one list at once, and a label can get a new name meanwhile.
    private static func merged<Item: Hashable>(_ mine: [Item], with theirs: [Item], base: [Item]) -> [Item] {
        guard mine != base else { return theirs }
        let removed = Set(base).subtracting(mine), added = mine.filter { !base.contains($0) && !theirs.contains($0) }
        let result = theirs.filter { !removed.contains($0) } + added
        return Set(result) == Set(mine) ? mine : result
    }

    /// This edit without the fields that depend on other tasks, on the cycles or on who is on the team.
    /// Only those can be refused because of something a teammate did.
    func withoutReferences(_ confirmed: TeamTaskFields) -> TeamTaskFields {
        var result = self
        (result.type, result.parentId, result.assigneeId, result.cycleId) = (confirmed.type, confirmed.parentId, confirmed.assigneeId, confirmed.cycleId)
        for (_, path) in Self.links { result[keyPath: path] = confirmed[keyPath: path] }
        return result
    }
}

struct TeamTask: Decodable {
    let id: UUID
    let ticketNumber: Int
    let version: Int
    let createdAt: Date
    let completedAt: Date?
    let pullRequests: [TaskPullRequest]
    let details: TeamTaskDetails
    var fields: TeamTaskFields

    private enum CodingKeys: CodingKey { case id, ticketNumber, version, createdAt, completedAt, pullRequests }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        ticketNumber = try values.decode(Int.self, forKey: .ticketNumber)
        version = try values.decode(Int.self, forKey: .version)
        createdAt = try values.decode(Date.self, forKey: .createdAt)
        completedAt = try values.decodeIfPresent(Date.self, forKey: .completedAt)
        pullRequests = try values.decodeIfPresent([TaskPullRequest].self, forKey: .pullRequests) ?? []
        details = try TeamTaskDetails(from: decoder)
        fields = try TeamTaskFields(from: decoder)
        fields.settleDueDay()
        for (_, path) in TeamTaskFields.links { fields[keyPath: path].sort { $0.uuidString < $1.uuidString } }
    }
}

/// A team's columns in the server's order. A category from a newer server shows as open
/// work, so one status cannot keep the others from loading.
struct TeamStatuses: Decodable {
    private struct Item: Decodable { let id, name, category: String, color: String? }
    private enum CodingKeys: CodingKey { case statuses }
    let list: [TaskBoardStatus]

    init(from decoder: Decoder) throws {
        list = try decoder.container(keyedBy: CodingKeys.self).decode([Item].self, forKey: .statuses).map {
            TaskBoardStatus(id: $0.id, name: $0.name, category: TaskWorkflow(rawValue: $0.category) ?? .todo, color: $0.color)
        }
    }
}

struct TeamChanges: Decodable {
    enum Change: Decodable {
        /// Without a task, it was deleted.
        case task(UUID, TeamTask?)
        case statuses([TaskBoardStatus])
        /// One label, project or cycle, to put in the team's lists.
        case plan((inout TeamPlan) -> Void)
        /// A kind from a newer server.
        case other

        private enum CodingKeys: CodingKey { case kind, id, task, status, label, project, cycle }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            switch try values.decode(String.self, forKey: .kind) {
            case "task": self = .task(try values.decode(UUID.self, forKey: .id), try values.decodeIfPresent(TeamTask.self, forKey: .task))
            case "status": self = .statuses(try values.decode(TeamStatuses.self, forKey: .status).list)
            case TeamLabel.kind: self = try Self.plan(TeamLabel.self, values, .label)
            case TeamProject.kind: self = try Self.plan(TeamProject.self, values, .project)
            case TeamCycle.kind: self = try Self.plan(TeamCycle.self, values, .cycle)
            default: self = .other
            }
        }

        private static func plan<Item: TeamPlanItem>(_ type: Item.Type, _ values: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) throws -> Change {
            let id = try values.decode(UUID.self, forKey: .id), item = try values.decodeIfPresent(Item.self, forKey: key)
            return .plan { $0.set(id, item) }
        }
    }
    /// What this reads. Notes and comments have their own sync.
    static let kinds = ["task", "status", TeamLabel.kind, TeamProject.kind, TeamCycle.kind]
    let changes: [Change]
    let cursor: Int
    let hasMore: Bool

    /// The server sends fractions of a second only when there are some.
    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer()
            let text = try value.decode(String.self).replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
            guard let date = try? Date(text, strategy: .iso8601) else {
                throw DecodingError.dataCorruptedError(in: value, debugDescription: "Invalid date")
            }
            return date
        }
        return decoder
    }()
}

protocol TeamTaskAPI: TeamTrashAPI {
    func statuses(team: UUID) async throws -> [TaskBoardStatus]
    func members(team: UUID) async throws -> [OrganizationMember]
    func plan(team: UUID) async throws -> TeamPlan
    func changes(team: UUID, after cursor: Int) async throws -> TeamChanges
    func createTask(team: UUID, id: UUID, fields: [String: Any]) async throws -> TeamTask
    func updateTask(team: UUID, id: UUID, fields: [String: Any]) async throws -> TeamTask
    func deleteTask(team: UUID, id: UUID) async throws
    func linkPullRequest(team: UUID, task: UUID, url: String) async throws -> TeamTask
    func unlinkPullRequest(team: UUID, task: UUID, _ pullRequest: TaskPullRequest) async throws
}
#endif
