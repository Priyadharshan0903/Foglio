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

@MainActor
private func withSession(_ api: WorkspaceAPI, _ body: (WorkspaceSession, AppState) async throws -> Void) async rethrows {
    let suite = "FoglioInbox-\(UUID())", defaults = UserDefaults(suiteName: suite)!
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
    let personal = Store(root: root); personal.load()
    let state = AppState(defaults: defaults)
    try await body(WorkspaceSession(state: state, personal: personal, defaults: defaults, api: api), state)
}

@MainActor
func inboxTests() async {
    Check.suite("Inbox") {}
    let api = FixtureWorkspaceAPI(), server = api.inbox, ben = (id: UUID(), name: "Ben Ortiz" as String?)
    await withSession(api) { session, state in
        let inbox = session.inbox
        @MainActor func words() -> [String] { (inbox.notifications ?? []).map { "\(inbox.actor(of: $0)) \(inbox.action(of: $0))" } }
        await session.refreshInbox()
        Check.expect(!session.hasInbox && server.reads == 0, "someone without a team has no inbox")
        session.usePersonal()
        await session.perform(.list)
        Check.expect(session.hasInbox && session.activeTeam == nil && inbox.notifications == nil, "Personal has the inbox of the person's teams")

        let person = OrganizationMember(userId: ben.id, role: "member", joinedAt: Date(), isCurrentUser: false, name: "Ben Ortiz")
        try! api.server(api.first.id).people = [OrganizationMember(userId: api.me, role: "owner", joinedAt: Date(), isCurrentUser: true), person]
        let task = UUID(), other = UUID()
        for (id, title) in [(task, "Search"), (other, "Other")] {
            _ = try! await api.server(api.first.id).createTask(team: api.first.id, id: id, fields: ["title": title, "statusId": "todo", "rank": id == task ? "a" : "b"])
        }
        server.add("assigned", team: api.first.id, task: task, by: ben, assignee: api.me)
        server.add("assigned", team: api.first.id, task: other, by: ben, assignee: ben.id)
        server.add("assigned", team: api.first.id, task: other, by: ben, assignee: UUID())
        server.add("status", team: api.first.id, task: task, by: (UUID(), nil), status: "In review")
        server.add("comment", team: api.third.id, task: UUID(), by: ben, text: "Ready?")
        server.add("reply", team: api.first.id, task: task, by: nil, text: "Yes")
        server.add("reminder", team: api.first.id, task: task, by: ben)
        await session.refreshInbox()
        let unnamed = words()[2]
        Check.equal(words(), ["Deleted account replied", "Ben Ortiz commented", unnamed, "Ben Ortiz assigned this to a former member",
                              "Ben Ortiz assigned this to Ben Ortiz", "Ben Ortiz assigned this to you"], "each kind is put in words, and an unknown one is left out")
        Check.expect(unnamed.hasPrefix("Person ") && unnamed.hasSuffix("changed the status to In review"), "someone without a name has a code")
        Check.equal(inbox.unread, 6, "the count leaves out what is not shown")
        let memberReads = try! api.server(api.first.id).memberReads
        await session.refreshInbox()
        Check.equal(try! api.server(api.first.id).memberReads, memberReads, "the people are read once")

        // MARK: Opening
        state.section = .inbox
        await session.open(inbox.notifications!.last!)
        Check.expect(session.activeTeam == api.first && state.taskEdit?.id == task && state.taskEdit?.isNew == false && state.section == .inbox,
                     "opening a notification switches to its team, gets the task and shows it over the inbox")
        Check.expect(inbox.unread == 5 && !server.unread.contains(1), "and marks it as read")

        session.store.editingTaskIds = [task]
        state.taskDraftChanged = true
        let requests = state.taskCloseRequests, assigned = inbox.notifications!.first { $0.id == 2 }!
        await session.open(assigned)
        Check.expect(state.taskEdit?.id == task && state.taskCloseRequests == requests + 1 && inbox.notice != nil && server.unread.contains(2),
                     "unsaved changes are asked about and stay, and the notification stays unread")
        await session.open(inbox.notifications!.first { $0.teamId == api.third.id }!)
        Check.expect(session.activeTeam == api.first && state.taskEdit?.id == task, "also when the notification is from another team")
        await session.open(inbox.notifications!.first { $0.id == 6 }!)
        Check.expect(state.taskEdit?.id == task && !server.unread.contains(6), "a notification about the open task is just marked as read")
        state.taskDraftChanged = false
        let late = UUID()
        _ = try! await api.server(api.first.id).createTask(team: api.first.id, id: late, fields: ["title": "Late", "statusId": "todo", "rank": "c"])
        server.add("comment", team: api.first.id, task: late, ticket: "PLAT-3", by: ben, text: "New")
        await inbox.refresh()
        let closing = Task { try? await Task.sleep(for: .milliseconds(120)); session.store.editingTaskIds = [] }
        await session.open(inbox.notifications![0]); await closing.value
        Check.expect(state.taskEdit?.id == late && inbox.notice == nil, "an open task without changes gives way, and a task that just arrived is found")
        state.closeTask()

        await session.open(inbox.notifications!.first { $0.teamId == api.third.id }!)
        Check.expect(session.activeTeam == api.third && state.taskEdit == nil && inbox.notice?.contains("deleted") == true && server.unread.contains(5),
                     "a task that is gone is explained and stays unread")
        api.offline = true
        await session.open(assigned)
        Check.expect(session.activeTeam == api.third && session.message != nil && inbox.opening == nil, "a team that cannot be opened is explained")
        api.offline = false
        await session.perform(.list, selecting: api.first.id); await session.syncTasks()
        api.offline = true
        await session.open(assigned)
        Check.expect(state.taskEdit?.id == other, "a task that is on this Mac opens without the server")
        Check.expect(inbox.notifications!.first { $0.id == 2 }!.isUnread && inbox.problem != nil, "and stays unread until the server knows")
        api.offline = false
        state.closeTask()

        // MARK: Marking
        await inbox.refresh()
        Check.expect(inbox.problem == nil, "a problem goes away when the server answers")
        let item = inbox.notifications!.first { $0.id == 6 }!
        await inbox.mark(item, read: false)
        Check.expect(server.unread.contains(6) && inbox.notifications!.first { $0.id == 6 }!.isUnread, "one can be marked as unread again")
        server.refuses = true
        let unread = inbox.unread
        await inbox.markAllRead()
        Check.expect(inbox.unread == unread && inbox.problem == "Refused.", "a refused change is taken back and explained")
        server.refuses = false
        let newer = server.add("comment", team: api.first.id, task: task, by: ben, text: "Later")
        await inbox.markAllRead()
        Check.expect(server.unread == [newer] && inbox.unread == 1 && inbox.notifications?.first?.id == newer, "one that arrived after the list was read stays unread")
        await inbox.markAllRead()
        Check.expect(server.unread.isEmpty && inbox.unread == 0, "then nothing is unread")

        // MARK: Pages
        for _ in 0..<7 { server.add("comment", team: api.first.id, task: task, by: ben, text: "More") }
        server.pageSize = 3
        await inbox.refresh()
        let all = inbox.notifications!.count
        inbox.reset()
        await inbox.refresh()
        Check.expect(all == 15 && inbox.notifications?.count == 3 && inbox.hasMore && inbox.unread == 7, "a refresh keeps every page that is shown, and the first load reads one")
        await inbox.loadMore()
        server.add("comment", team: api.first.id, task: task, by: ben, text: "Newest")
        await inbox.refresh()
        Check.expect(inbox.notifications!.map(\.id) == Array(inbox.notifications!.last!.id...inbox.notifications!.first!.id).reversed()
                     && inbox.notifications!.count >= 7, "older pages follow without a gap after a new one arrives")
        let shown = inbox.notifications![1]
        server.afterRead = { await inbox.mark(shown, read: true) }
        await inbox.refresh()
        Check.expect(inbox.notifications!.first { $0.id == shown.id }?.isUnread == false && inbox.unread == 7, "an answer from before a change does not undo it")
        await inbox.markAllRead()
        Check.expect(inbox.unread == 0 && server.unread.isEmpty, "marking all covers the pages that are not shown")

        // MARK: Following
        Check.equal(await session.follows(task), false, "the editor knows whether the person follows the task")
        Check.expect((try? await session.follow(true, task: task)) == true && server.following == [task], "following")
        Check.expect((try? await session.follow(false, task: task)) == false && server.following.isEmpty, "and unfollowing")

        server.add("comment", team: api.first.id, task: task, by: ben, text: "Secret")
        server.afterRead = { await session.signOut() }
        await inbox.refresh()
        Check.expect(inbox.notifications == nil && inbox.unread == 0 && !session.hasInbox && state.section == .today, "signing out clears the inbox, also of an answer that is on its way")
    }
}

/// Two people on a disposable server. The second one was invited to the team.
@MainActor
func inboxScenario(team: WorkspaceTeam, owner: LocalWorkspaceAPI, guest: LocalWorkspaceAPI) async throws {
    Check.suite("Inbox — Go server") {}
    guard let me = try await guest.members(team: team.id).first(where: \.isCurrentUser)?.id else { return Check.expect(false, "the guest is on the team") }
    let task = UUID()
    try await withSession(guest) { session, state in
        session.usePersonal()
        await session.perform(.list)
        await session.refreshInbox(); await session.inbox.markAllRead()
        Check.equal(session.inbox.unread, 0, "everything can be marked as read")
        _ = try await owner.createTask(team: team.id, id: task, fields: ["title": "Write the guide", "statusId": "todo", "rank": "zzz", "assigneeId": me.uuidString])
        await session.refreshInbox()
        let inbox = session.inbox, item = inbox.notifications?.first
        Check.expect(inbox.unread == 1 && item?.taskTitle == "Write the guide" && item.map(inbox.action) == "assigned this to you", "an assignment arrives while Personal is open")
        guard let item else { return }
        await session.open(item)
        Check.expect(session.activeTeam?.id == team.id && state.taskEdit?.task.label == "Write the guide" && inbox.unread == 0, "it opens in its team and is read")
        await inbox.refresh()
        Check.equal(inbox.unread, 0, "the server knows that it is read")
        state.closeTask()

        @MainActor func say(_ text: String) async throws {
            _ = try await owner.addComment(team: team.id, task: task, id: UUID(), operation: UUID(), parent: nil, body: text)
            await inbox.refresh()
        }
        try await say("Any news?")
        Check.expect(inbox.notifications?.first?.commentText == "Any news?" && inbox.unread == 1, "a comment on a followed task arrives")
        await inbox.mark(inbox.notifications![0], read: true); await inbox.mark(inbox.notifications![0], read: false)
        Check.equal(inbox.unread, 1, "one can be marked as unread again")
        let followed = await session.follows(task), stopped = try await session.follow(false, task: task)
        try await say("Nobody hears this")
        Check.expect(followed == true && !stopped && inbox.unread == 1, "nothing arrives after unfollowing")
        let again = try await session.follow(true, task: task)
        try await say("Back")
        Check.expect(again && inbox.unread == 2, "and it does after following again")
        await inbox.markAllRead(); await inbox.refresh()
        Check.equal(inbox.unread, 0, "the server marks all as read")
    }
}
#endif
