#if FOGLIO_DEV
import Foundation

struct TeamTrash: Decodable {
    struct Item: Decodable, Identifiable {
        let task: TeamTask
        let trashedAt: Date?
        var id: UUID { task.id }

        private enum CodingKeys: CodingKey { case trashedAt }

        init(from decoder: Decoder) throws {
            task = try TeamTask(from: decoder)
            trashedAt = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(Date.self, forKey: .trashedAt)
        }
    }

    enum CodingKeys: String, CodingKey { case items = "tasks", hasMore }
    /// Newest first.
    let items: [Item]
    let hasMore: Bool
}

protocol TeamTrashAPI {
    func trash(team: UUID) async throws -> TeamTrash
    /// Brings a deleted task back with its number, links and history.
    func restoreTask(team: UUID, id: UUID) async throws -> TeamTask
    /// Only for a task in the trash. Nothing can bring it back.
    func eraseTask(team: UUID, id: UUID) async throws
}

extension LocalWorkspaceAPI {
    func trash(team: UUID) async throws -> TeamTrash {
        try TeamChanges.decoder.decode(TeamTrash.self, from: await send("GET", "teams/\(team)/tasks/trash"))
    }

    func restoreTask(team: UUID, id: UUID) async throws -> TeamTask {
        let data = try await send("POST", "teams/\(team)/tasks/\(id)/restore", headers: ["Idempotency-Key": UUID().uuidString])
        return try TeamChanges.decoder.decode(TeamTask.self, from: data)
    }

    func eraseTask(team: UUID, id: UUID) async throws {
        _ = try await send("DELETE", "teams/\(team)/tasks/\(id)", query: [URLQueryItem(name: "permanent", value: "true")],
                           headers: ["Idempotency-Key": UUID().uuidString])
    }
}

extension WorkspaceSession {
    /// Sends waiting changes first, so that a task deleted here a moment ago is in the list.
    func trash() async -> Result<TeamTrash, WorkspaceError>? {
        guard let team = activeTeam?.id else { return nil }
        await syncTasks()
        do {
            let trash = try await api.trash(team: team)
            return team == activeTeam?.id ? .success(trash) : nil
        } catch {
            guard team == activeTeam?.id, !Task.isCancelled else { return nil }
            return .failure(WorkspaceError(message: await explainAccess(error)))
        }
    }

    func restoreTask(_ id: UUID) async -> String? {
        await changeTeam { api, _, team in
            _ = try await api.restoreTask(team: team, id: id)
            // A delete that is still waiting here would put it back.
            self.store.forgetDeletedTask(id)
        }
    }

    func eraseTask(_ id: UUID) async -> String? {
        await changeTeam { api, _, team in try await api.eraseTask(team: team, id: id) }
    }
}
#endif
