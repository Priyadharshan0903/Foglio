#if FOGLIO_DEV
import Foundation
@testable import FoglioCore

/// The rules of the Go server that comments depend on. The same scenarios also run against
/// the real server when `FOGLIO_TEST_API_PORT` is set.
final class FakeCommentServer {
    fileprivate var list: [[String: Any]] = []
    fileprivate var operations: [UUID: UUID] = [:]
    fileprivate var used: Set<UUID> = []
    /// Tasks that are in the trash.
    var hidden: Set<UUID> = []
    var managers: Set<UUID> = []
    private var second = 0

    fileprivate func now() -> String { second += 1; return Date(timeIntervalSince1970: 1_790_000_000 + Double(second) * 2_400).formatted(.iso8601) }
    fileprivate func index(_ id: UUID) throws -> Int {
        guard let index = list.firstIndex(where: { $0["id"] as! String == id.uuidString }) else { throw refusal(404) }
        return index
    }
    fileprivate func refusal(_ status: Int) -> WorkspaceError { WorkspaceError(inputRejected: status == 400, status: status, message: "Refused (\(status)).") }
    fileprivate func decode<T: Decodable>(_ value: Any) throws -> T {
        try TeamChanges.decoder.decode(T.self, from: JSONSerialization.data(withJSONObject: value))
    }
    fileprivate func replies(to id: String) -> Bool { list.contains { $0["parentId"] as? String == id } }
    func add(_ body: String, by author: UUID, on task: UUID, to parent: UUID? = nil) -> UUID {
        let id = UUID()
        list.append(comment(id, body, author, task, parent))
        return id
    }
    fileprivate func comment(_ id: UUID, _ body: String, _ author: UUID, _ task: UUID, _ parent: UUID?) -> [String: Any] {
        used.insert(id)
        return ["id": id.uuidString, "taskId": task.uuidString, "parentId": parent?.uuidString ?? NSNull(), "authorId": author.uuidString, "body": body,
                "createdAt": now(), "editedAt": NSNull(), "resolvedAt": NSNull(), "deletedAt": NSNull()]
    }
}

/// One person's connection, which can drop before or after the server has saved. After a
/// lost response it stays down.
final class FakeCommentAPI: TaskCommentAPI {
    let server: FakeCommentServer?, me: UUID
    let real: TaskCommentAPI?
    var offline = false, loseNextResponse = false
    var pageSize = 100
    var reads = 0, writes = 0
    var beforeWrite: (() async -> Void)?, afterRead: (() async -> Void)?
    init(_ server: FakeCommentServer, me: UUID) { self.server = server; self.me = me; real = nil }
    init(_ real: TaskCommentAPI) { self.real = real; server = nil; me = UUID() }

    private func write<T>(_ body: () async throws -> T) async throws -> T {
        if offline { throw URLError(.cannotConnectToHost) }
        if let beforeWrite { self.beforeWrite = nil; await beforeWrite() }
        writes += 1
        let result = try await body()
        if loseNextResponse { (loseNextResponse, offline) = (false, true); throw URLError(.networkConnectionLost) }
        return result
    }

    func comments(team: UUID, task: UUID, after: UUID?) async throws -> TaskCommentPage {
        if offline { throw URLError(.cannotConnectToHost) }
        reads += 1
        let page: TaskCommentPage
        if let real { page = try await real.comments(team: team, task: task, after: after) } else {
            guard !server!.hidden.contains(task) else { throw server!.refusal(404) }
            let start = try after.map { try server!.index($0) + 1 } ?? 0
            let rest = server!.list.dropFirst(start).filter { $0["taskId"] as! String == task.uuidString }
            page = try server!.decode(["comments": Array(rest.prefix(pageSize)), "hasMore": rest.count > pageSize])
        }
        if let afterRead { self.afterRead = nil; await afterRead() }
        return page
    }

    func addComment(team: UUID, task: UUID, id: UUID, operation: UUID, parent: UUID?, body: String) async throws -> TaskComment {
        try await write {
            if let real { return try await real.addComment(team: team, task: task, id: id, operation: operation, parent: parent, body: body) }
            let server = server!
            if let item = server.operations[operation] {
                guard item == id else { throw server.refusal(409) }
                return try server.decode(server.list[server.index(id)])
            }
            guard !server.used.contains(id) else { throw server.refusal(409) }
            guard !server.hidden.contains(task) else { throw server.refusal(404) }
            if let parent {
                guard let index = try? server.index(parent), server.list[index]["parentId"] is NSNull else { throw server.refusal(400) }
            }
            guard body.unicodeScalars.count <= 20_000, !body.allSatisfy(\.isWhitespace) else { throw server.refusal(400) }
            server.list.append(server.comment(id, body, me, task, parent))
            server.operations[operation] = id
            return try server.decode(server.list[server.index(id)])
        }
    }

    func editComment(team: UUID, id: UUID, body: String) async throws -> TaskComment {
        try await write {
            if let real { return try await real.editComment(team: team, id: id, body: body) }
            let server = server!, index = try server.index(id)
            guard server.list[index]["deletedAt"] is NSNull else { throw server.refusal(404) }
            guard server.list[index]["authorId"] as? String == me.uuidString else { throw server.refusal(403) }
            if server.list[index]["body"] as! String != body { server.list[index]["editedAt"] = server.now() }
            server.list[index]["body"] = body
            return try server.decode(server.list[index])
        }
    }

    func resolveComment(team: UUID, id: UUID, _ resolved: Bool) async throws -> TaskComment {
        try await write {
            if let real { return try await real.resolveComment(team: team, id: id, resolved) }
            let server = server!, index = try server.index(id)
            guard server.list[index]["parentId"] is NSNull || !resolved else { throw server.refusal(400) }
            server.list[index]["resolvedAt"] = resolved ? server.now() : NSNull()
            return try server.decode(server.list[index])
        }
    }

    func deleteComment(team: UUID, id: UUID) async throws {
        try await write {
            if let real { return try await real.deleteComment(team: team, id: id) }
            let server = server!, index = try server.index(id), comment = server.list[index]
            guard comment["deletedAt"] is NSNull else { throw server.refusal(404) }
            guard comment["authorId"] as? String == me.uuidString || server.managers.contains(me) else { throw server.refusal(403) }
            if server.replies(to: id.uuidString) {
                (server.list[index]["body"], server.list[index]["deletedAt"]) = ("", server.now())
                return
            }
            server.list.remove(at: index)
            if let parent = comment["parentId"] as? String, !server.replies(to: parent) {
                server.list.removeAll { $0["id"] as! String == parent && !($0["deletedAt"] is NSNull) }
            }
        }
    }
}
#endif
