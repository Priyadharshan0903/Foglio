#if FOGLIO_DEV
import Foundation

protocol TeamPlanAPI {
    func plan(team: UUID) async throws -> TeamPlan
    func add<Item: TeamPlanItem>(team: UUID, id: UUID, fields: [String: Any]) async throws -> Item
    func edit<Item: TeamPlanItem>(team: UUID, id: UUID, fields: [String: Any]) async throws -> Item
    func delete<Item: TeamPlanItem>(_ type: Item.Type, team: UUID, id: UUID) async throws
    func share(team: UUID, project: UUID, with other: UUID) async throws -> TeamProject
    func unshare(team: UUID, project: UUID, from other: UUID) async throws
}

extension LocalWorkspaceAPI {
    func plan(team: UUID) async throws -> TeamPlan {
        async let labels: [TeamLabel] = list(team)
        async let projects: [TeamProject] = list(team)
        async let cycles: [TeamCycle] = list(team)
        var plan = TeamPlan()
        (plan.labels, plan.projects, plan.cycles) = try await (labels, projects, cycles)
        return plan
    }

    private func list<Item: TeamPlanItem>(_ team: UUID) async throws -> [Item] {
        let data = try await send("GET", "teams/\(team)/\(Item.kind)s")
        return try TeamChanges.decoder.decode([String: [Item]].self, from: data)[Item.kind + "s", default: []].sorted(by: Item.inOrder)
    }

    func add<Item: TeamPlanItem>(team: UUID, id: UUID, fields: [String: Any]) async throws -> Item {
        try await write("POST", "teams/\(team)/\(Item.kind)s", fields.merging(["id": id.uuidString]) { $1 })
    }
    func edit<Item: TeamPlanItem>(team: UUID, id: UUID, fields: [String: Any]) async throws -> Item {
        try await write("PATCH", "teams/\(team)/\(Item.kind)s/\(id)", fields)
    }
    func delete<Item: TeamPlanItem>(_ type: Item.Type, team: UUID, id: UUID) async throws {
        _ = try await send("DELETE", "teams/\(team)/\(Item.kind)s/\(id)", headers: ["Idempotency-Key": UUID().uuidString])
    }
    func share(team: UUID, project: UUID, with other: UUID) async throws -> TeamProject {
        try await write("PUT", "teams/\(team)/projects/\(project)/teams/\(other)", nil)
    }
    func unshare(team: UUID, project: UUID, from other: UUID) async throws {
        _ = try await send("DELETE", "teams/\(team)/projects/\(project)/teams/\(other)", headers: ["Idempotency-Key": UUID().uuidString])
    }

    private func write<Item: Decodable>(_ method: String, _ path: String, _ fields: [String: Any]?) async throws -> Item {
        let body = try fields.map { try JSONSerialization.data(withJSONObject: $0) }
        return try TeamChanges.decoder.decode(Item.self, from: await send(method, path, body: body, headers: ["Idempotency-Key": UUID().uuidString]))
    }
}

/// These only work online and return what went wrong, for the view to show.
extension WorkspaceSession {
    /// Without an ID, it is new.
    func save<Item: TeamPlanItem>(_ type: Item.Type, id: UUID?, fields: [String: Any]) async -> String? {
        guard !fields.isEmpty else { return nil }
        return await changeTeam { api, sync, team in
            let item: Item = if let id { try await api.edit(team: team, id: id, fields: fields) } else { try await api.add(team: team, id: UUID(), fields: fields) }
            sync.show(item.id, item)
        }
    }

    func delete<Item: TeamPlanItem>(_ item: Item) async -> String? {
        await changeTeam { api, sync, team in
            do { try await api.delete(Item.self, team: team, id: item.id) } catch let error as WorkspaceError where error.status == 404 {}
            sync.show(item.id, Item?.none)
        }
    }

    func share(_ project: TeamProject, with other: UUID, _ on: Bool) async -> String? {
        await changeTeam { api, sync, team in
            if on {
                sync.show(project.id, try await api.share(team: team, project: project.id, with: other))
            } else {
                try await api.unshare(team: team, project: project.id, from: other)
                var left = project
                left.teamIds.removeAll { $0 == other }
                sync.show(project.id, other == team ? nil : left)
            }
        }
    }
}
#endif
