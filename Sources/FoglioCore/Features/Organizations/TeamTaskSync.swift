#if FOGLIO_DEV
import Foundation

/// Keeps one team library in step with the server. The library on this Mac stays the
/// working copy. Whatever differs from the last version the server confirmed is
/// still unsent, so edits made offline or before a crash need no separate queue.
@MainActor
final class TeamTaskSync {
    struct Conflict: Equatable { let ticketID: String; let noteID: UUID }
    struct Outcome {
        var conflict: Conflict?
        var problem: String?
        /// An edit that the server refused and that is undone here, so it is said only once.
        var undone: String?
    }

    private struct Confirmed: Codable, Equatable {
        var ticketNumber: Int
        var version: Int
        var fields: TeamTaskFields
        /// Set before sending, so a lost response is not mistaken for a teammate's edit.
        var sentDescription: String?

        func withoutLinks(to deleted: Set<UUID>) -> Confirmed {
            var result = self
            result.fields = fields.withoutLinks(to: deleted)
            return result
        }
    }
    private struct Saved: Codable, Equatable {
        var cursor = 0
        var confirmed: [UUID: Confirmed] = [:]
        var ranks: [UUID: String] = [:]
        /// Absent in files from before pull requests were shown.
        var pullRequests: [UUID: [TaskPullRequest]]?
        /// The last known people, for work offline. Absent in files from before they could be assigned.
        var people: [TeamPerson]?
        /// The last known labels, projects and cycles, for work offline.
        var plan: TeamPlan?
        /// The moment that stands for each confirmed due day in this library. In another time
        /// zone it can be on a different day, which is not an edit. Absent in files from
        /// before days were shared.
        var dueDates: [UUID: Date]?
        /// Absent in files from before they were shown.
        var details: [UUID: TeamTaskDetails]?
        /// Which fields the version that wrote this knew. Absent in files from before links were shared, 1 before cycles and 2 before due days.
        var format: Int?
        /// Raise this when tasks gain a field, so that everything is read once more.
        static let currentFormat = 3
    }

    private let store: Store
    private let team: WorkspaceTeam
    private let api: TeamTaskAPI
    private var saved: Saved
    private var written: Saved?
    /// The team's columns, or `nil` until the server has sent them since the team was opened.
    private var statuses: [TaskBoardStatus]?
    /// Whether the server has sent the people since the team was opened, or since it refused one.
    private var peopleLoaded = false
    private var planLoaded = false
    /// Called with the old and new name of a project, because this Mac also uses names to find it.
    private let renamed: (String, String) -> Void
    /// The last confirmed version of the tasks that were deleted here since the team was opened, for undo.
    private var undoable: [UUID: Confirmed] = [:]
    private var stopped = false
    private(set) var running = false
    private var url: URL { store.root.appendingPathComponent("team-sync.json") }

    init(store: Store, team: WorkspaceTeam, api: TeamTaskAPI, renamed: @escaping (String, String) -> Void = { _, _ in }) {
        self.store = store; self.team = team; self.api = api; self.renamed = renamed
        let url = store.root.appendingPathComponent("team-sync.json")
        saved = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
        // Reading from the start finds what an older version skipped.
        if saved.pullRequests == nil || saved.people == nil || saved.format != Saved.currentFormat { saved.cursor = 0 }
        for id in saved.confirmed.keys { saved.confirmed[id]?.fields.settleDueDay() }
        store.pullRequests = saved.pullRequests ?? [:]
        store.people = saved.people ?? []
        store.plan = saved.plan ?? TeamPlan()
        store.taskDetails = saved.details ?? [:]
        (saved.pullRequests, saved.people, saved.format) = (store.pullRequests, store.people, Saved.currentFormat)
    }

    /// Another store may now own this folder, so a request still in flight must not write to it.
    func stop() { stopped = true }

    /// Receives first and then sends, so a description is always compared with the
    /// newest one. While a task is open, only pull requests change, because its editor
    /// saves every field.
    func run() async throws -> Outcome {
        var outcome = Outcome()
        guard !running, !stopped else { return outcome }
        running = true
        defer { running = false }
        guard try await receive(&outcome), store.editingTaskIds.isEmpty else { return outcome }
        if try await send(&outcome) { _ = try await receive(&outcome) }
        return outcome
    }

    // MARK: - Receiving

    private func receive(_ outcome: inout Outcome) async throws -> Bool {
        var cursor = saved.cursor, changed: [UUID: TeamTask?] = [:], restarted = cursor == 0, more = true
        var plan = [(inout TeamPlan) -> Void]()
        while more {
            do {
                let page = try await api.changes(team: team.id, after: cursor)
                for change in page.changes {
                    switch change {
                    case .task(let id, let task): changed.updateValue(task, forKey: id)
                    case .statuses(let list): statuses = list
                    case .plan(let change): plan.append(change)
                    case .other: break
                    }
                }
                more = page.hasMore && page.cursor > cursor
                cursor = page.cursor
            } catch let error as WorkspaceError where error.status == 409 && !restarted {
                // The server's data was replaced. Read it from the start.
                (cursor, changed, restarted) = (0, [:], true)
                (statuses, plan, planLoaded) = (nil, [], false)
            }
            guard !stopped else { return false }
        }
        show(pullRequests: changed)
        show(details: changed)
        await updatePlan(plan)
        guard !stopped else { return false }
        // The cursor stays, so the rest is read again once the task closes.
        guard store.editingTaskIds.isEmpty else { return false }
        let assigned = Set(changed.values.compactMap { $0?.fields.assigneeId })
        if !peopleLoaded || !assigned.isSubset(of: store.assignablePeople.map(\.id)) { await loadPeople() }
        let columns = try await columns(for: changed.values.compactMap { $0?.fields.statusId })
        guard !stopped, store.editingTaskIds.isEmpty else { return false }
        guard store.applyTeamStatuses(columns, confirmed: saved.confirmed.mapValues(\.fields.statusId)) else { throw storageError }
        return try apply(changed, cursor: cursor, complete: restarted, &outcome)
    }

    /// A teammate may have moved a task to a column that was added after the last load.
    private func columns(for used: [String]) async throws -> [TaskBoardStatus] {
        if let statuses, used.allSatisfy({ id in statuses.contains { $0.id == id } }) { return statuses }
        let list = try await api.statuses(team: team.id)
        statuses = list
        return list
    }

    /// Takes the list that the server returned for an edit made here.
    func show(statuses list: [TaskBoardStatus]) throws {
        guard !stopped else { return }
        statuses = list
        guard store.applyTeamStatuses(list, confirmed: saved.confirmed.mapValues(\.fields.statusId)) else { throw storageError }
    }

    /// Before a column is deleted, because the server can only move the tasks it knows to be there.
    func sendMoves(to status: String) async throws {
        while running { try await Task.sleep(for: .milliseconds(20)) }
        let outcome = try await run()
        guard store.tasks.contains(where: { $0.statusID == status && saved.confirmed[$0.id]?.fields.statusId != status }) else { return }
        throw WorkspaceError(message: outcome.problem ?? "Some tasks in this column were not sent yet. Close the open task and try again.")
    }

    /// Without an answer the last list stays, because tasks can still be received and sent.
    func loadPeople() async {
        guard let members = try? await api.members(team: team.id), !stopped, store.setPeople(members.map(\.person)) else { return }
        (saved.people, peopleLoaded) = (store.people, true)
        try? save()
    }

    /// The change feed leaves out labels and projects from before the server had them, so
    /// the lists are read once as well. Without an answer the last ones stay.
    private func updatePlan(_ changes: [(inout TeamPlan) -> Void]) async {
        if !planLoaded, let plan = try? await api.plan(team: team.id) {
            planLoaded = true
            show(plan)
        } else if !changes.isEmpty {
            var plan = store.plan
            for change in changes { change(&plan) }
            show(plan)
        }
    }

    func show<Item: TeamPlanItem>(_ id: UUID, _ item: Item?) {
        var plan = store.plan
        plan.set(id, item)
        show(plan)
    }

    private func show(_ plan: TeamPlan) {
        guard !stopped, plan != store.plan else { return }
        let names = Dictionary(uniqueKeysWithValues: store.plan.projects.map { ($0.id, $0.name) })
        store.plan = plan
        saved.plan = plan
        for project in plan.projects { if let old = names[project.id], old != project.name { store.moveProjectLogo(from: old, to: project.name); renamed(old, project.name) } }
        try? save()
    }

    private func show(pullRequests changed: [UUID: TeamTask?]) {
        var all = store.pullRequests
        for (id, task) in changed {
            let linked = task?.pullRequests ?? []
            all[id] = linked.isEmpty ? nil : linked
        }
        if all != store.pullRequests { store.pullRequests = all }
        saved.pullRequests = all
    }

    private func show(details changed: [UUID: TeamTask?]) {
        var all = store.taskDetails
        for (id, task) in changed { all[id] = task?.details }
        if all != store.taskDetails { store.taskDetails = all }
        saved.details = all
    }

    func link(_ url: String, to task: UUID) async throws {
        let updated = try await api.linkPullRequest(team: team.id, task: task, url: url)
        if !stopped { show(pullRequests: [task: updated]) }
    }

    func unlink(_ pullRequest: TaskPullRequest, from task: UUID) async throws {
        do { try await api.unlinkPullRequest(team: team.id, task: task, pullRequest) } catch let error as WorkspaceError where error.status == 404 {}
        guard !stopped else { return }
        store.pullRequests[task]?.removeAll { $0.id == pullRequest.id }
        if store.pullRequests[task]?.isEmpty == true { store.pullRequests[task] = nil }
        saved.pullRequests = store.pullRequests
    }

    private func apply(_ changed: [UUID: TeamTask?], cursor: Int, complete: Bool, _ outcome: inout Outcome) throws -> Bool {
        var next = saved
        // On the first sync, tasks already on this Mac go below the team's tasks.
        let first = next.ranks.isEmpty
        if !first { next.ranks = TeamRank.assign(store.manuallyOrderedTasks.map(\.id), keeping: next.ranks) }
        if complete { next.confirmed = next.confirmed.filter { changed[$0.key] != nil } }
        let deleted = Set(store.taskWorkspace.deletedTasks ?? [])
        var skipped = false, tasks = store.tasks, removed = Set<UUID>(), copies: [(note: Note, ticketID: String)] = []
        let known = Set(tasks.map(\.id)).union(changed.compactMap { $0.value?.id })
        var positions = Dictionary(uniqueKeysWithValues: tasks.enumerated().map { ($1.id, $0) })

        for i in tasks.indices { keepDueDay(of: &tasks[i], next) }
        for (id, server) in changed {
            guard let server else {
                // One without a confirmed version came back here with an undo, and is restored when changes are sent.
                if next.confirmed.removeValue(forKey: id) != nil { removed.insert(id) }
                continue
            }
            let before = next.confirmed[id]
            // Until the delete is sent it can be undone. The change is read again then.
            if deleted.contains(id), before != nil { skipped = true; continue }
            next.confirmed[id] = Confirmed(ticketNumber: server.ticketNumber, version: server.version, fields: server.fields)
            if deleted.contains(id) { continue }
            guard let index = positions[id] else {
                positions[id] = tasks.count
                tasks.append(item(for: server))
                next.ranks[id] = server.fields.rank
                continue
            }
            let local = TeamTaskFields(tasks[index], rank: next.ranks[id] ?? server.fields.rank, in: store, known: known,
                                       confirmed: before?.fields.statusId ?? server.fields.statusId)
            // Without a confirmed version, an untouched server copy is an upload whose
            // response was lost, so edits here are newer. Otherwise the server's is safer.
            let base = before?.fields ?? (server.version == 1 ? server.fields : local)
            var merged = local.merged(with: server.fields, base: base)
            let bothEdited = before.map {
                local.description != $0.fields.description && server.fields.description != $0.fields.description
                    && server.fields.description != $0.sentDescription
            } ?? (server.version > 1)
            if bothEdited, local.description != server.fields.description {
                merged.description = server.fields.description
                if !local.description.isEmpty {
                    let ticketID = "\(team.ticketKey)-\(server.ticketNumber)"
                    copies.append((Note(title: "\(ticketID): other description", body: local.description), ticketID))
                }
            }
            write(merged, over: local, to: &tasks[index], completedAt: server.completedAt)
            next.ranks[id] = merged.rank
        }

        if !removed.isEmpty { next.confirmed = next.confirmed.mapValues { $0.withoutLinks(to: removed) } }

        // A confirmed task that is missing here without being deleted was lost, for
        // example with a damaged file. Read the whole team again to get it back.
        let lost = next.confirmed.keys.contains { positions[$0] == nil && !deleted.contains($0) }
        next.cursor = lost && !complete ? 0 : !skipped ? cursor : complete ? 0 : saved.cursor

        tasks.removeAll { removed.contains($0.id) }
        for i in tasks.indices {
            tasks[i].ticketKey = team.ticketKey
            if let confirmed = next.confirmed[tasks[i].id] { tasks[i].ticketNumber = confirmed.ticketNumber }
            guard !removed.isEmpty else { continue }
            if let parent = tasks[i].parentID, removed.contains(parent) { tasks[i].parentID = nil }
            tasks[i].blockedBy?.removeAll(where: removed.contains)
            tasks[i].relatedTo?.removeAll(where: removed.contains)
            tasks[i].duplicateOf?.removeAll(where: removed.contains)
        }
        let present = Set(tasks.map(\.id))
        next.ranks = next.ranks.filter { present.contains($0.key) }
        let ranks = next.ranks
        let order = tasks.map(\.id).filter { ranks[$0] != nil }
            .sorted { (ranks[$0]!, $0.uuidString) < (ranks[$1]!, $1.uuidString) }
            + store.manuallyOrderedTasks.map(\.id).filter { present.contains($0) && ranks[$0] == nil }
        next.ranks = TeamRank.assign(order, keeping: ranks)

        for copy in copies {
            store.upsert(copy.note)
            outcome.conflict = Conflict(ticketID: copy.ticketID, noteID: copy.note.id)
        }
        guard store.applyTeamTasks(tasks, order: order) else { throw storageError }
        saved = next
        try save()
        return true
    }

    private func item(for server: TeamTask) -> TaskItem {
        var task = TaskItem(id: server.id, label: server.fields.title, lane: store.defaultLane, createdAt: server.createdAt)
        var empty = server.fields
        empty.description = ""; empty.statusId = ""; empty.type = .task; empty.priority = 0; empty.assigneeId = nil; empty.project = nil
        empty.labels = []; empty.cycleId = nil; empty.dueOn = nil; empty.estimate = nil; empty.parentId = nil
        for (_, path) in TeamTaskFields.links { empty[keyPath: path] = [] }
        write(server.fields, over: empty, to: &task, completedAt: server.completedAt)
        return task
    }

    /// Writes only what changed, which keeps details the server does not know about.
    private func write(_ new: TeamTaskFields, over old: TeamTaskFields, to task: inout TaskItem, completedAt: Date?) {
        if new.title != old.title { task.label = new.title }
        if new.description != old.description { task.meta = new.description }
        if new.statusId != old.statusId {
            if let status = store.statuses.first(where: { $0.id == new.statusId }) {
                task.place(in: status)
                if task.done, let completedAt { task.completedAt = completedAt }
            } else {
                task.wait(for: new.statusId, completedAt: completedAt)
            }
        }
        if new.type != old.type { task.setType(new.type) }
        if new.priority != old.priority { task.priority = TaskPriority(rawValue: new.priority) }
        if new.assigneeId != old.assigneeId { store.assign(new.assigneeId.map(Assignee.person) ?? .nobody, to: &task) }
        if new.project != old.project { task.project = new.project }
        if new.labels != old.labels { task.labels = new.labels }
        if new.cycleId != old.cycleId { task.cycleID = new.cycleId }
        if new.dueOn != old.dueOn { task.dueDate = new.dueOn?.date() }
        if new.estimate != old.estimate { task.estimate = new.estimate }
        if new.parentId != old.parentId { task.parentID = new.parentId }
        if new.blockedBy != old.blockedBy { task.blockedBy = new.blockedBy }
        if new.relatesTo != old.relatesTo { task.relatedTo = new.relatesTo }
        if new.duplicates != old.duplicates { task.duplicateOf = new.duplicates }
    }

    /// After travelling to another time zone, the same moment can be on another day.
    private func keepDueDay(of task: inout TaskItem, _ saved: Saved) {
        guard let day = saved.confirmed[task.id]?.fields.dueOn, let date = task.dueDate, CalendarDay(date) != day,
              saved.dueDates?[task.id] == Self.wholeSeconds(date) else { return }
        task.dueDate = day.date()
    }

    private func noteDueDates() {
        var dates: [UUID: Date] = [:]
        for task in store.tasks {
            guard let day = saved.confirmed[task.id]?.fields.dueOn, let date = task.dueDate else { continue }
            dates[task.id] = CalendarDay(date) == day ? Self.wholeSeconds(date) : saved.dueDates?[task.id]
        }
        saved.dueDates = dates
    }

    /// The library is saved that way.
    private static func wholeSeconds(_ date: Date) -> Date { Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down)) }

    // MARK: - Sending

    /// New tasks go first and without relations, because a parent or blocker may be
    /// new as well. Returns whether the server has something new to read back.
    private func send(_ outcome: inout Outcome) async throws -> Bool {
        saved.ranks = TeamRank.assign(store.manuallyOrderedTasks.map(\.id), keeping: saved.ranks)
        var sent = false
        defer { if !stopped { try? save() } }

        let new = store.tasks.filter { saved.confirmed[$0.id] == nil }
            .sorted { ($0.ticketNumber ?? .max, $0.createdAt, $0.id.uuidString) < ($1.ticketNumber ?? .max, $1.createdAt, $1.id.uuidString) }
        for id in new.map(\.id) {
            guard var fields = fields(of: id) else { continue }
            fields.parentId = nil
            for (_, path) in TeamTaskFields.links { fields[keyPath: path] = [] }
            do {
                let task = try await api.createTask(team: team.id, id: id, fields: fields.changes(from: nil))
                guard !stopped else { return false }
                saved.confirmed[id] = Confirmed(ticketNumber: task.ticketNumber, version: task.version, fields: fields)
                sent = true
            } catch let error as WorkspaceError where error.status == 409 {
                guard !stopped else { return false }
                if try await restore(id) { sent = true }
            } catch let error as WorkspaceError where error.status == 400 {
                outcome.problem = problem(id, error)
            }
            guard !stopped else { return false }
        }

        let known = Set(store.tasks.map(\.id))
        let edited = store.tasks.filter { task in
            guard let confirmed = confirmed(task.id), let rank = saved.ranks[task.id] else { return false }
            return TeamTaskFields(task, rank: rank, in: store, known: known, confirmed: confirmed.fields.statusId) != confirmed.fields
        }
        // An edit can depend on one to another task, such as moving the last sub-item away
        // before a story becomes a task. So a refused one is tried again after the others.
        var refused: [UUID] = []
        for id in edited.map(\.id) {
            do {
                if try await update(id) { sent = true }
            } catch let error as WorkspaceError where error.status == 400 { refused.append(id) }
            guard !stopped else { return false }
        }
        for id in refused {
            do {
                if try await update(id) { sent = true }
            } catch let error as WorkspaceError where error.status == 400 {
                if try await settle(id, error, &outcome) { sent = true }
            }
            guard !stopped else { return false }
        }

        for id in store.taskWorkspace.deletedTasks ?? [] {
            if saved.confirmed[id] != nil {
                do { try await api.deleteTask(team: team.id, id: id) } catch let error as WorkspaceError where error.status == 404 {}
                guard !stopped else { return false }
                undoable[id] = saved.confirmed.removeValue(forKey: id)
                saved.confirmed = saved.confirmed.mapValues { $0.withoutLinks(to: [id]) }
                try save()
                sent = true
            }
            store.forgetDeletedTask(id)
        }
        return sent
    }

    /// Undoing a delete brings back an ID that the server has in its trash. The task gets its
    /// place on the board back, and what teammates changed before the delete is read next.
    private func restore(_ id: UUID) async throws -> Bool {
        let task: TeamTask
        do { task = try await api.restoreTask(team: team.id, id: id) } catch let error as WorkspaceError where error.status == 404 {
            if !stopped { store.replaceTaskID(id) }
            return false
        }
        guard !stopped else { return false }
        let confirmed = undoable.removeValue(forKey: id) ?? Confirmed(ticketNumber: task.ticketNumber, version: task.version, fields: task.fields)
        saved.confirmed[id] = confirmed
        saved.ranks[id] = confirmed.fields.rank
        let ranks = saved.ranks
        let order = store.manuallyOrderedTasks.map(\.id).sorted { (ranks[$0] ?? "", $0.uuidString) < (ranks[$1] ?? "", $1.uuidString) }
        guard store.applyTeamTasks(store.tasks, order: order) else { throw storageError }
        return true
    }

    /// Without links to tasks that were deleted here, because those are not removed from it one by one.
    private func confirmed(_ id: UUID) -> Confirmed? { saved.confirmed[id]?.withoutLinks(to: Set(store.taskWorkspace.deletedTasks ?? [])) }

    /// Sends what changed since the last confirmed version. Returns whether there was anything to send.
    private func update(_ id: UUID, to edited: TeamTaskFields? = nil) async throws -> Bool {
        guard var confirmed = confirmed(id), let fields = edited ?? fields(of: id), fields != confirmed.fields else { return false }
        var changes = fields.changes(from: confirmed.fields)
        if changes["description"] != nil {
            changes["baseVersion"] = confirmed.version
            confirmed.sentDescription = fields.description
            saved.confirmed[id] = confirmed
            try save()
        }
        do {
            let task = try await api.updateTask(team: team.id, id: id, fields: changes)
            guard !stopped else { return false }
            // Only what was sent is confirmed. A teammate's change in the same
            // response arrives with the next read, where it can be merged.
            saved.confirmed[id] = Confirmed(ticketNumber: task.ticketNumber, version: task.version, fields: fields)
        } catch let error as WorkspaceError where error.status == 404 || error.status == 412 {}
        return true
    }

    /// Undoes the part of an edit that the server will not accept because of something a
    /// teammate did, and sends the rest. Otherwise it would be refused again on every sync.
    private func settle(_ id: UUID, _ error: WorkspaceError, _ outcome: inout Outcome) async throws -> Bool {
        guard let confirmed = confirmed(id), let edited = fields(of: id) else { return false }
        let kept = edited.withoutReferences(confirmed.fields)
        guard kept != edited, store.editingTaskIds.isEmpty else {
            outcome.problem = problem(id, error)
            return false
        }
        do { _ = try await update(id, to: kept) } catch let error as WorkspaceError where error.status == 400 {
            outcome.problem = problem(id, error)
            return false
        }
        guard !stopped, store.editingTaskIds.isEmpty, let index = store.tasks.firstIndex(where: { $0.id == id }), let now = fields(of: id) else { return true }
        var tasks = store.tasks
        write(now.merged(with: kept, base: edited), over: now, to: &tasks[index], completedAt: tasks[index].completedAt)
        guard store.applyTeamTasks(tasks, order: store.manuallyOrderedTasks.map(\.id)) else { throw storageError }
        peopleLoaded = false
        outcome.undone = "Your change to \(name(id)) was undone. \(error.message)"
        return true
    }

    /// Without links to tasks that the server does not have yet. They are sent once it does.
    private func fields(of id: UUID) -> TeamTaskFields? {
        guard let task = store.tasks.first(where: { $0.id == id }) else { return nil }
        if saved.ranks[id] == nil { saved.ranks = TeamRank.assign(store.manuallyOrderedTasks.map(\.id), keeping: saved.ranks) }
        return TeamTaskFields(task, rank: saved.ranks[id]!, in: store, known: Set(saved.confirmed.keys),
                              confirmed: saved.confirmed[id]?.fields.statusId)
    }

    private func problem(_ id: UUID, _ error: WorkspaceError) -> String {
        // The assignee may have left the team.
        peopleLoaded = false
        return "\(name(id)) could not be sent. \(error.message)"
    }

    private func name(_ id: UUID) -> String {
        store.tasks.first { $0.id == id }.map { $0.ticketNumber == nil ? "“\($0.label)”" : $0.ticketID } ?? "A task"
    }

    private var storageError: WorkspaceError {
        WorkspaceError(message: "Couldn’t save team tasks on this Mac. \(store.persistenceError ?? "")")
    }

    private func save() throws {
        noteDueDates()
        guard saved != written else { return }
        do {
            try JSONEncoder().encode(saved).write(to: url, options: .atomic)
            written = saved
        } catch {
            throw WorkspaceError(message: "Couldn’t save team tasks on this Mac. \(error.localizedDescription)")
        }
    }
}
#endif
