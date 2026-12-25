#if FOGLIO_DEV
import Foundation

/// The task fields that teammates share. Lanes, attachments, related links and the
/// free-text assignee have no place on the server yet and stay on this Mac.
struct TeamTaskFields: Codable, Equatable {
    var title: String
    var description: String
    var statusId: String
    var rank: String
    var type: TaskType
    var priority: Int
    var project: String?
    var labels: [String]
    var dueAt: Date?
    var estimate: Int?
    var parentId: UUID?
    var blockedBy: [UUID]

    /// A due date is saved in whole seconds, so compare it that way too.
    @MainActor
    init(_ task: TaskItem, rank: String, in store: Store, known: Set<UUID>) {
        let status = store.status(for: task)
        title = task.label
        description = task.meta
        // The server has only the built-in columns. A column added on this Mac is
        // shared as the built-in one of the same kind.
        statusId = status.isBuiltIn ? status.id : TaskBoardStatus.starters.first { $0.category == status.category }!.id
        self.rank = rank
        type = task.taskType
        priority = task.taskPriority.rawValue
        project = task.project.flatMap { $0.isEmpty ? nil : $0 }
        labels = task.labels ?? []
        dueAt = task.dueDate.map { Date(timeIntervalSince1970: $0.timeIntervalSince1970.rounded(.down)) }
        estimate = task.estimate
        parentId = task.parentID.flatMap { known.contains($0) ? $0 : nil }
        blockedBy = Set(task.blockedBy ?? []).filter { known.contains($0) && $0 != task.id }.sorted { $0.uuidString < $1.uuidString }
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
        add("project", \.project) { $0 }
        add("labels", \.labels) { $0 }
        add("dueAt", \.dueAt) { $0?.formatted(.iso8601) }
        add("estimate", \.estimate) { $0 }
        add("parentId", \.parentId) { $0?.uuidString }
        add("blockedBy", \.blockedBy) { $0.map(\.uuidString) }
        return json
    }

    /// Fields changed on this Mac stay. Everything else takes the server's value.
    func merged(with server: TeamTaskFields, base: TeamTaskFields) -> TeamTaskFields {
        var result = self
        func take<T: Equatable>(_ path: WritableKeyPath<TeamTaskFields, T>) {
            if self[keyPath: path] == base[keyPath: path] { result[keyPath: path] = server[keyPath: path] }
        }
        take(\.title); take(\.description); take(\.statusId); take(\.rank); take(\.type); take(\.priority)
        take(\.project); take(\.labels); take(\.dueAt); take(\.estimate); take(\.parentId); take(\.blockedBy)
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
        fields = try TeamTaskFields(from: decoder)
        fields.blockedBy.sort { $0.uuidString < $1.uuidString }
    }
}

struct TeamChanges: Decodable {
    struct Change: Decodable {
        let kind: String
        let id: UUID
        /// Absent when the task was deleted.
        let task: TeamTask?
    }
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

protocol TeamTaskAPI {
    func changes(team: UUID, after cursor: Int) async throws -> TeamChanges
    func createTask(team: UUID, id: UUID, fields: [String: Any]) async throws -> TeamTask
    func updateTask(team: UUID, id: UUID, fields: [String: Any]) async throws -> TeamTask
    func deleteTask(team: UUID, id: UUID) async throws
    func linkPullRequest(team: UUID, task: UUID, url: String) async throws -> TeamTask
    func unlinkPullRequest(team: UUID, task: UUID, _ pullRequest: TaskPullRequest) async throws
}
#endif
