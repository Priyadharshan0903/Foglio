#if FOGLIO_DEV
import Foundation

struct TaskComment: Decodable, Identifiable, Equatable {
    let id: UUID
    let taskId: UUID
    /// The first comment of the thread. Threads are one level deep.
    let parentId: UUID?
    /// Missing after that account was deleted.
    let authorId: UUID?
    let body: String
    let createdAt: Date
    let editedAt: Date?
    let resolvedAt: Date?
    /// Set on a deleted comment that still has replies. Its body is empty.
    let deletedAt: Date?

    static let longestBody = 20_000
}

struct TaskCommentPage: Decodable {
    let comments: [TaskComment]
    let hasMore: Bool
}

protocol TaskCommentAPI {
    func comments(team: UUID, task: UUID, after: UUID?) async throws -> TaskCommentPage
    /// Repeating an ID with its operation returns the comment as it is now and posts nothing.
    func addComment(team: UUID, task: UUID, id: UUID, operation: UUID, parent: UUID?, body: String) async throws -> TaskComment
    func editComment(team: UUID, id: UUID, body: String) async throws -> TaskComment
    func resolveComment(team: UUID, id: UUID, _ resolved: Bool) async throws -> TaskComment
    func deleteComment(team: UUID, id: UUID) async throws
}

extension LocalWorkspaceAPI {
    func comments(team: UUID, task: UUID, after: UUID?) async throws -> TaskCommentPage {
        let query = after.map { [URLQueryItem(name: "after", value: $0.uuidString)] } ?? []
        return try TeamChanges.decoder.decode(TaskCommentPage.self, from: await send("GET", "teams/\(team)/tasks/\(task)/comments", query: query))
    }

    func addComment(team: UUID, task: UUID, id: UUID, operation: UUID, parent: UUID?, body: String) async throws -> TaskComment {
        var fields = ["id": id.uuidString, "body": body]
        fields["parentId"] = parent?.uuidString
        return try await write("POST", "teams/\(team)/tasks/\(task)/comments", fields, operation)
    }

    func editComment(team: UUID, id: UUID, body: String) async throws -> TaskComment {
        try await write("PATCH", "teams/\(team)/comments/\(id)", ["body": body])
    }

    func resolveComment(team: UUID, id: UUID, _ resolved: Bool) async throws -> TaskComment {
        try await write("PATCH", "teams/\(team)/comments/\(id)", ["resolved": resolved])
    }

    func deleteComment(team: UUID, id: UUID) async throws {
        _ = try await send("DELETE", "teams/\(team)/comments/\(id)", headers: ["Idempotency-Key": UUID().uuidString])
    }

    private func write(_ method: String, _ path: String, _ fields: [String: Any], _ operation: UUID = UUID()) async throws -> TaskComment {
        let body = try JSONSerialization.data(withJSONObject: fields)
        return try TeamChanges.decoder.decode(TaskComment.self, from: await send(method, path, body: body, headers: ["Idempotency-Key": operation.uuidString]))
    }
}
#endif
