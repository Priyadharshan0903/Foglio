#if FOGLIO_DEV
import Foundation

struct TeamNotification: Decodable, Identifiable, Equatable {
    enum Kind: String { case assigned, status, comment, reply }
    let id: Int
    /// A newer server may send kinds this version does not know.
    let kind: String
    let teamId: UUID
    let taskId: UUID
    let ticket: String
    let taskTitle: String
    let commentText: String?
    /// Missing after that account was deleted.
    let actorId: UUID?
    let actorName: String?
    let assigneeId: UUID?
    let statusName: String?
    let createdAt: Date
    var readAt: Date?

    var known: Kind? { Kind(rawValue: kind) }
    var isUnread: Bool { readAt == nil }
}

struct NotificationPage: Decodable {
    let notifications: [TeamNotification]
    let hasMore: Bool
    /// For the whole inbox and not only this page.
    let unreadCount: Int
}

struct TaskSubscription: Decodable { let subscribed: Bool }

protocol InboxAPI {
    /// Newest first, from every team.
    func notifications(before: Int?) async throws -> NotificationPage
    func markNotification(_ id: Int, read: Bool) async throws
    func markNotificationsRead(upTo: Int) async throws
    func follows(team: UUID, task: UUID) async throws -> Bool
    func follow(_ on: Bool, team: UUID, task: UUID) async throws -> Bool
}

extension LocalWorkspaceAPI {
    func notifications(before: Int?) async throws -> NotificationPage {
        let query = before.map { [URLQueryItem(name: "before", value: String($0))] } ?? []
        return try TeamChanges.decoder.decode(NotificationPage.self, from: await send("GET", "inbox", query: query))
    }

    func markNotification(_ id: Int, read: Bool) async throws {
        _ = try await send("PATCH", "inbox/\(id)", body: JSONEncoder().encode(["read": read]))
    }

    func markNotificationsRead(upTo: Int) async throws {
        _ = try await send("POST", "inbox/read", body: JSONEncoder().encode(["upTo": upTo]))
    }

    func follows(team: UUID, task: UUID) async throws -> Bool {
        try JSONDecoder().decode(TaskSubscription.self, from: await send("GET", "teams/\(team)/tasks/\(task)/subscription")).subscribed
    }

    func follow(_ on: Bool, team: UUID, task: UUID) async throws -> Bool {
        try JSONDecoder().decode(TaskSubscription.self, from: await send(on ? "PUT" : "DELETE", "teams/\(team)/tasks/\(task)/subscription")).subscribed
    }
}
#endif
