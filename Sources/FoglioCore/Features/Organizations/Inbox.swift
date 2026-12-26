#if FOGLIO_DEV
import Foundation
import Observation

/// What happened on the tasks a person follows, in all of their teams. Nothing is saved on this Mac.
@Observable @MainActor
final class Inbox {
    typealias API = InboxAPI & TeamTaskAPI

    private let api: API
    /// Whether an error means that the person is signed out.
    private let endsSession: (Error) -> Bool
    /// Every kind, also the ones that are not shown, so pages follow each other without a gap.
    private var loaded: [TeamNotification]?
    private var unreadCount = 0
    private(set) var hasMore = false
    private(set) var loadingMore = false
    /// Why the inbox could not be loaded or changed.
    private(set) var problem: String?
    /// Why the last notification could not be opened.
    var notice: String?
    /// The notification whose task is being opened.
    var opening: Int?
    /// By team, for the names in an assignment.
    private var people: [UUID: [TeamPerson]] = [:]
    @ObservationIgnored private var asked: Set<UUID> = []
    @ObservationIgnored private var loading = false
    /// Counts changes made here. A list that was read during one may be from before it.
    @ObservationIgnored private var version = 0
    @ObservationIgnored private var writes = 0
    /// Counts sign-outs, so an answer for the last person is not shown to the next one.
    @ObservationIgnored private var person = 0

    init(api: API, endsSession: @escaping (Error) -> Bool) { self.api = api; self.endsSession = endsSession }

    /// `nil` until the server has answered.
    var notifications: [TeamNotification]? { loaded?.filter { $0.known != nil } }

    /// Leaves out the ones that are not shown, because nobody could read them.
    var unread: Int { max(0, unreadCount - (loaded ?? []).count { $0.known == nil && $0.isUnread }) }

    func reset() {
        person += 1
        (loaded, unreadCount, hasMore, problem, notice) = (nil, 0, false, nil, nil)
        (people, asked) = ([:], [])
    }

    /// Reads as far back as the list goes now, so nothing under the pointer goes away.
    func refresh() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        let current = person
        do {
            var before: Int, list: [TeamNotification], page: NotificationPage
            repeat {
                before = version
                let oldest = loaded?.last?.id ?? .max
                page = try await api.notifications(before: nil)
                list = page.notifications
                while page.hasMore, let last = list.last?.id, last > oldest {
                    page = try await api.notifications(before: last)
                    list += page.notifications
                }
                // A change still on its way refreshes again when it ends.
                guard person == current, writes == 0 else { return }
            } while before != version
            if loaded != list { loaded = list }
            (unreadCount, hasMore, problem) = (page.unreadCount, page.hasMore, nil)
        } catch { fail(error, current) }
        guard person == current else { return }
        await loadPeople()
    }

    func loadMore() async {
        guard hasMore, !loading, let last = loaded?.last?.id else { return }
        (loading, loadingMore) = (true, true)
        defer { (loading, loadingMore) = (false, false) }
        let current = person, before = version
        do {
            let page = try await api.notifications(before: last)
            // After a change, this page may still say what was true before it.
            guard person == current, writes == 0, version == before else { return }
            loaded? += page.notifications
            (hasMore, problem) = (page.hasMore, nil)
        } catch { fail(error, current) }
        guard person == current else { return }
        await loadPeople()
    }

    func mark(_ notification: TeamNotification, read: Bool) async {
        guard let index = loaded?.firstIndex(where: { $0.id == notification.id }), loaded?[index].isUnread == read else { return }
        let before = (loaded, unreadCount)
        loaded?[index].readAt = read ? Date() : nil
        unreadCount += read ? -1 : 1
        await write(orRestore: before) { try await self.api.markNotification(notification.id, read: read) }
    }

    /// Up to the newest one that is shown. One that arrived since then stays unread.
    func markAllRead() async {
        guard let list = loaded, let newest = notifications?.first?.id, unread > 0 else { return }
        let before = (loaded, unreadCount)
        loaded = list.map {
            var item = $0
            if item.id <= newest, item.isUnread { item.readAt = Date() }
            return item
        }
        // Older pages are read now too.
        unreadCount = loaded?.count(where: \.isUnread) ?? 0
        await write(orRestore: before) { try await self.api.markNotificationsRead(upTo: newest) }
    }

    private func write(orRestore before: ([TeamNotification]?, Int), _ send: () async throws -> Void) async {
        let current = person
        writes += 1
        var failure: Error?
        do { try await send() } catch let error as WorkspaceError where error.status == 404 {} catch { failure = error }
        writes -= 1
        version += 1
        guard person == current else { return }
        if failure != nil { (loaded, unreadCount) = before }
        await refresh()
        if let failure { fail(failure, current) }
    }

    /// Leaving the page cancels its request, which is not a problem.
    private func fail(_ error: Error, _ current: Int) {
        guard person == current, !Task.isCancelled, !endsSession(error) else { return }
        problem = WorkspaceSession.explain(error)
    }

    // MARK: - Words

    /// Only an assignment needs this. The server sends the name of the person who did something.
    private func loadPeople() async {
        let assignments = (loaded ?? []).filter { $0.known == .assigned && $0.assigneeId.map(asked.contains) == false }
        for (team, items) in Dictionary(grouping: assignments, by: \.teamId) {
            let current = person
            guard let members = try? await api.members(team: team), person == current else { continue }
            people[team] = members.map(\.person)
            asked.formUnion(items.compactMap(\.assigneeId))
        }
    }

    func actor(of item: TeamNotification) -> String {
        item.actorId.map { TeamPerson(id: $0, name: item.actorName).label } ?? item.actorName ?? "Deleted account"
    }

    func action(of item: TeamNotification) -> String {
        switch item.known {
        case .assigned:
            guard let assignee = item.assigneeId, let known = people[item.teamId] else { return "changed the assignee" }
            guard let person = known.first(where: { $0.id == assignee }) else { return "assigned this to a former member" }
            return person.isCurrentUser ? "assigned this to you" : "assigned this to \(person.label)"
        case .status: return item.statusName.map { "changed the status to \($0)" } ?? "changed the status"
        case .comment: return "commented"
        case .reply: return "replied"
        case nil: return ""
        }
    }
}
#endif
