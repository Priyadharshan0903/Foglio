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

extension WorkspaceSession {
    /// `nil` for people the server would refuse. Changes go straight to the server and are
    /// never kept for later, because a column that only this Mac has would lose its tasks.
    var statusEditing: StatusEditing? {
        guard activeOrganization?.canManage == true else { return nil }
        return StatusEditing(categories: TaskWorkflow.allCases, hasColors: true, add: { name, category, color in
            await self.changeTeam { api, sync, team in
                try sync.show(statuses: await api.addStatus(team: team, fields: [
                    "id": UUID().uuidString.lowercased(), "name": name, "category": category.rawValue, "color": color ?? NSNull()
                ]))
            }
        }, edit: { status, name, color in
            var fields: [String: Any] = [:]
            if name != status.name { fields["name"] = name }
            if color != status.color { fields["color"] = color ?? NSNull() }
            guard !fields.isEmpty else { return nil }
            return await self.changeTeam { api, sync, team in try sync.show(statuses: await api.editStatus(team: team, id: status.id, fields: fields)) }
        }, move: { id, position in
            await self.changeTeam { api, sync, team in try sync.show(statuses: await api.editStatus(team: team, id: id, fields: ["position": position])) }
        }, delete: { status, destination in
            var needsDestination = false
            let problem = await self.changeTeam { api, sync, team in
                try await sync.sendMoves(to: status.id)
                do { try await api.deleteStatus(team: team, id: status.id, movingTasksTo: destination) } catch let error as WorkspaceError where error.status == 409 && destination == nil {
                    needsDestination = true
                    throw error
                }
                try sync.show(statuses: self.store.statuses.filter { $0.id != status.id })
            }
            return problem.map { StatusEditing.Refusal(message: $0, needsDestination: needsDestination) }
        })
    }
}
#endif
