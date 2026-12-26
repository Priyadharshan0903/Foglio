#if FOGLIO_DEV
import Foundation

protocol TeamTrashAPI {
    /// Brings a deleted task back with its number, links and history.
    func restoreTask(team: UUID, id: UUID) async throws -> TeamTask
}

extension LocalWorkspaceAPI {
    func restoreTask(team: UUID, id: UUID) async throws -> TeamTask {
        let data = try await send("POST", "teams/\(team)/tasks/\(id)/restore", headers: ["Idempotency-Key": UUID().uuidString])
        return try TeamChanges.decoder.decode(TeamTask.self, from: data)
    }
}
#endif
