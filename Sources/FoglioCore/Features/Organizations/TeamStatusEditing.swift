#if FOGLIO_DEV
import Foundation

protocol TeamStatusAPI {
    /// Adding and editing return the whole list.
    func addStatus(team: UUID, fields: [String: Any]) async throws -> [TaskBoardStatus]
    func editStatus(team: UUID, id: String, fields: [String: Any]) async throws -> [TaskBoardStatus]
    /// Without a destination, the server refuses a status that has tasks.
    func deleteStatus(team: UUID, id: String, movingTasksTo destination: String?) async throws
}

extension LocalWorkspaceAPI {
    func addStatus(team: UUID, fields: [String: Any]) async throws -> [TaskBoardStatus] {
        try await saveStatus("POST", "teams/\(team)/statuses", fields)
    }

    func editStatus(team: UUID, id: String, fields: [String: Any]) async throws -> [TaskBoardStatus] {
        try await saveStatus("PATCH", "teams/\(team)/statuses/\(id)", fields)
    }

    func deleteStatus(team: UUID, id: String, movingTasksTo destination: String?) async throws {
        _ = try await send("DELETE", "teams/\(team)/statuses/\(id)", query: destination.map { [URLQueryItem(name: "moveTo", value: $0)] } ?? [],
                           headers: ["Idempotency-Key": UUID().uuidString])
    }

    private func saveStatus(_ method: String, _ path: String, _ fields: [String: Any]) async throws -> [TaskBoardStatus] {
        let data = try await send(method, path, body: JSONSerialization.data(withJSONObject: fields), headers: ["Idempotency-Key": UUID().uuidString])
        return try JSONDecoder().decode(TeamStatuses.self, from: data).list
    }
}
#endif
