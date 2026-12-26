#if FOGLIO_DEV
import Foundation
@testable import FoglioCore

/// One person's notifications, as the server keeps them.
final class FakeInbox: InboxAPI {
    private var items: [[String: Any]] = []
    var following: Set<UUID> = []
    var pageSize = 50
    var reads = 0
    var refuses = false
    var afterRead: (() async -> Void)?
    private var clock = 0

    @discardableResult
    func add(_ kind: String, team: UUID, task: UUID, ticket: String = "PLAT-1", title: String = "Search", by actor: (id: UUID, name: String?)?,
             text: String? = nil, assignee: UUID? = nil, status: String? = nil, read: Bool = false) -> Int {
        clock += 1
        let time = Date(timeIntervalSince1970: 1_790_000_000 + Double(clock) * 2_400).formatted(.iso8601)
        items.insert(["id": clock, "kind": kind, "teamId": team.uuidString, "taskId": task.uuidString, "ticket": ticket, "taskTitle": title,
                      "commentId": NSNull(), "commentText": text ?? NSNull(), "actorId": actor?.id.uuidString ?? NSNull(), "actorName": actor?.name ?? NSNull(),
                      "assigneeId": assignee?.uuidString ?? NSNull(), "statusName": status ?? NSNull(), "createdAt": time, "readAt": read ? time : NSNull()], at: 0)
        return clock
    }
    var unread: [Int] { items.filter { $0["readAt"] is NSNull }.map { $0["id"] as! Int } }
    private func answer() throws { if refuses { throw WorkspaceError(status: 500, message: "Refused.") } }

    func notifications(before: Int?) async throws -> NotificationPage {
        reads += 1
        let rest = items.filter { ($0["id"] as! Int) < before ?? .max }
        let body: [String: Any] = ["notifications": Array(rest.prefix(pageSize)), "hasMore": rest.count > pageSize, "unreadCount": unread.count]
        let page = try TeamChanges.decoder.decode(NotificationPage.self, from: JSONSerialization.data(withJSONObject: body))
        if let afterRead { self.afterRead = nil; await afterRead() }
        return page
    }
    private func mark(_ read: Bool, where matches: (Int) -> Bool) {
        for index in items.indices where matches(items[index]["id"] as! Int) { items[index]["readAt"] = read ? "2026-12-24T09:30:00Z" : NSNull() }
    }
    func markNotification(_ id: Int, read: Bool) async throws { try answer(); mark(read) { $0 == id } }
    func markNotificationsRead(upTo: Int) async throws { try answer(); mark(true) { $0 <= upTo } }
    func follows(team: UUID, task: UUID) async throws -> Bool { following.contains(task) }
    func follow(_ on: Bool, team: UUID, task: UUID) async throws -> Bool {
        try answer()
        if on { following.insert(task) } else { following.remove(task) }
        return on
    }
}
#endif
