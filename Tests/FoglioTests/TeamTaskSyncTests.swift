#if FOGLIO_DEV
import Foundation
@testable import FoglioCore

/// The rules of the Go server that sync depends on. The same scenarios also run
/// against the real server when `FOGLIO_TEST_API_PORT` is set.
final class FakeTeamServer: TeamTaskAPI, TeamPlanAPI, TeamStatusAPI {
    private var tasks: [UUID: [String: Any]] = [:]
    private var changed: [UUID: Int] = [:]
    private var descriptionVersions: [UUID: Int] = [:]
    private var cursor = 0, lastNumber = 0
    private var pullRequests: [Int: [String: Any]] = [:]
    private var linked: [UUID: Set<Int>] = [:]
    var columns: [[String: Any]] = ["backlog", "todo", "in_progress", "done"].map {
        ["id": $0, "name": $0 == "todo" ? "To do" : $0.prefix(1).uppercased() + $0.dropFirst().replacingOccurrences(of: "_", with: " "),
         "category": $0 == "in_progress" ? "inProgress" : $0, "color": NSNull()]
    }
    /// Not in the list although tasks use it, as when a column was added a moment ago.
    var unlisted: String?
    var statusReads = 0
    private let columnsChanged = UUID()

    var people: [OrganizationMember] = []
    var memberReads = 0
    func members(team: UUID) async throws -> [OrganizationMember] {
        memberReads += 1
        return people
    }

    private var plans: [String: [UUID: [String: Any]]] = [:]
    /// Like a label from before the server listed them, which is not in the change feed.
    func seed(_ kind: String, _ fields: [String: Any]) {
        let id = UUID()
        plans[kind, default: [:]][id] = Self.defaults[kind]!.merging(fields.merging(["id": id.uuidString]) { $1 }) { $1 }
    }
    private static let defaults: [String: [String: Any]] = [
        "label": ["color": NSNull()],
        "project": ["description": "", "status": "backlog", "leadId": NSNull(), "startOn": NSNull(), "targetOn": NSNull(), "teamIds": [String]()],
        "cycle": ["name": NSNull()]
    ]
    private var lastCycle = 0
    var planReads = 0
    func plan(team: UUID) async throws -> TeamPlan {
        planReads += 1
        func items<Item: TeamPlanItem>() throws -> [Item] { try plans[Item.kind, default: [:]].values.map { try decode($0) as Item }.sorted(by: Item.inOrder) }
        var plan = TeamPlan()
        (plan.labels, plan.projects, plan.cycles) = (try items(), try items(), try items())
        return plan
    }
    func add<Item: TeamPlanItem>(team: UUID, id: UUID, fields: [String: Any]) async throws -> Item {
        var defaults = Self.defaults[Item.kind]!.merging(["teamIds": [team.uuidString]]) { $1 }
        if Item.kind == "cycle" { defaults["number"] = lastCycle + 1 }
        try put(Item.kind, id, defaults.merging(fields.merging(["id": id.uuidString]) { $1 }) { $1 })
        if Item.kind == "cycle" { lastCycle += 1 }
        return try decode(plans[Item.kind]![id]!)
    }
    func edit<Item: TeamPlanItem>(team: UUID, id: UUID, fields: [String: Any]) async throws -> Item {
        guard let old = plans[Item.kind]?[id] else { throw reject(404) }
        try put(Item.kind, id, old.merging(fields) { $1 })
        if let name = fields["name"] as? String, let before = old["name"] as? String, name != before { rename(Item.kind, before, to: name) }
        return try decode(plans[Item.kind]![id]!)
    }
    func delete<Item: TeamPlanItem>(_ type: Item.Type, team: UUID, id: UUID) async throws {
        guard let old = plans[Item.kind]?.removeValue(forKey: id) else { throw reject(404) }
        record(id); planKinds[id] = Item.kind
        rename(Item.kind, old["name"] as? String ?? "", to: nil)
        for task in tasks.keys where tasks[task]!["cycleId"] as? String == id.uuidString { tasks[task]!["cycleId"] = NSNull(); record(task) }
    }
    func share(team: UUID, project: UUID, with other: UUID) async throws -> TeamProject {
        guard var item = plans["project"]?[project] else { throw reject(404) }
        item["teamIds"] = (item["teamIds"] as! [String]) + [other.uuidString]
        try put("project", project, item)
        return try decode(item)
    }
    func unshare(team: UUID, project: UUID, from other: UUID) async throws {
        guard var item = plans["project"]?[project] else { throw reject(404) }
        item["teamIds"] = (item["teamIds"] as! [String]).filter { $0 != other.uuidString }
        try put("project", project, item)
    }
    private var planKinds: [UUID: String] = [:]
    private func put(_ kind: String, _ id: UUID, _ item: [String: Any]) throws {
        let name = item["name"] as? String
        if kind == "cycle" {
            func day(_ item: [String: Any], _ key: String) -> String { item[key] as! String }
            guard !plans[kind, default: [:]].contains(where: { $0.key != id && day($0.value, "startsOn") <= day(item, "endsOn") && day(item, "startsOn") <= day($0.value, "endsOn") }) else {
                throw WorkspaceError(inputRejected: true, status: 409, message: "These dates overlap another cycle.")
            }
        } else if let name, plans[kind, default: [:]].contains(where: { $0.key != id && ($0.value["name"] as? String)?.lowercased() == name.lowercased() }) {
            throw WorkspaceError(inputRejected: true, status: 409, message: "A \(kind) with this name already exists.")
        }
        plans[kind, default: [:]][id] = item
        planKinds[id] = kind
        record(id)
    }
    private func rename(_ kind: String, _ old: String, to new: String?) {
        for id in tasks.keys {
            if kind == "label", let labels = tasks[id]!["labels"] as? [String], labels.contains(old) {
                tasks[id]!["labels"] = labels.compactMap { $0 == old ? new : $0 }; record(id)
            }
            if kind == "project", tasks[id]!["project"] as? String == old { tasks[id]!["project"] = new ?? NSNull(); record(id) }
        }
    }
    /// A new name on a task makes a label or project, and a known one gets the team's spelling.
    private func adopt(_ task: inout [String: Any]) throws {
        func name(_ kind: String, _ text: String) throws -> String {
            if let known = plans[kind, default: [:]].values.compactMap({ $0["name"] as? String }).first(where: { $0.lowercased() == text.lowercased() }) { return known }
            let id = UUID()
            try put(kind, id, Self.defaults[kind]!.merging(["id": id.uuidString, "name": text]) { $1 })
            return text
        }
        if let labels = task["labels"] as? [String] { task["labels"] = try labels.map { try name("label", $0) } }
        if let project = task["project"] as? String { task["project"] = try name("project", project) }
    }

    /// Tells every Mac at once. An older server only changes `columns`.
    func announceColumns() { record(columnsChanged) }
    func statuses(team: UUID) async throws -> [TaskBoardStatus] {
        statusReads += 1
        let list: TeamStatuses = try decode(["statuses": columns.filter { $0["id"] as? String != unlisted }])
        return list.list
    }
    func addStatus(team: UUID, fields: [String: Any]) async throws -> [TaskBoardStatus] {
        guard !columns.contains(where: { ($0["name"] as! String).caseInsensitiveCompare(fields["name"] as! String) == .orderedSame }) else {
            throw WorkspaceError(inputRejected: true, status: 409, message: "A status with this name already exists.")
        }
        let index = columns.lastIndex { $0["category"] as? String == fields["category"] as? String }.map { $0 + 1 } ?? columns.count
        columns.insert(fields, at: index)
        announceColumns()
        return try await statuses(team: team)
    }
    func editStatus(team: UUID, id: String, fields: [String: Any]) async throws -> [TaskBoardStatus] {
        guard let index = columns.firstIndex(where: { $0["id"] as? String == id }) else { throw WorkspaceError(status: 404, message: "This status no longer exists.") }
        guard fields.keys.allSatisfy({ ["name", "color", "position"].contains($0) }) else { throw reject(400) }
        let column = columns.remove(at: index).merging(fields.filter { $0.key != "position" }) { $1 }
        columns.insert(column, at: fields["position"] as? Int ?? index)
        announceColumns()
        return try await statuses(team: team)
    }
    func deleteStatus(team: UUID, id: String, movingTasksTo destination: String?) async throws {
        guard columns.contains(where: { $0["id"] as? String == id }) else { throw WorkspaceError(status: 404, message: "This status no longer exists.") }
        guard destination != nil || !tasks.values.contains(where: { $0["statusId"] as? String == id }) else {
            throw WorkspaceError(inputRejected: true, status: 409, message: "Choose another status for its tasks, including those in the trash.")
        }
        deleteColumn(id, movingTo: destination ?? "")
    }
    /// The server moves the tasks of a deleted column itself.
    func deleteColumn(_ id: String, movingTo other: String) {
        columns.removeAll { $0["id"] as? String == id }
        announceColumns()
        for task in tasks.keys where tasks[task]!["statusId"] as? String == id { tasks[task]!["statusId"] = other; record(task) }
    }
    /// Who the next tasks are created by.
    var creator: UUID?
    private func category(_ status: Any?) -> String? { columns.first { $0["id"] as? String == status as? String }?["category"] as? String }
    /// The times that follow from the column a task is in.
    private func setTimes(_ task: inout [String: Any]) {
        let category = category(task["statusId"])
        task["completedAt"] = category == "done" ? task["completedAt"] ?? "2026-01-02T10:00:00Z" : nil
        task["canceledAt"] = category == "canceled" ? task["canceledAt"] ?? "2026-01-03T10:00:00Z" : nil
        if category == "inProgress" { task["startedAt"] = task["startedAt"] ?? "2026-01-01T12:00:00Z" }
    }

    /// A pull request event that mentions this task.
    func deliver(_ id: UUID, _ number: Int, _ state: String, _ review: String) {
        pullRequests[number] = ["repositoryId": 7, "repository": "studio/app", "number": number, "title": "Search", "state": state, "review": review,
                                "url": "https://github.com/studio/app/pull/\(number)", "manual": false]
        linked[id, default: []].insert(number)
        record(id)
    }
    private func full(_ id: UUID) -> [String: Any]? {
        guard !trashed.contains(id), var task = tasks[id] else { return nil }
        task["pullRequests"] = (linked[id] ?? []).sorted().map { pullRequests[$0]! }
        for kind in Self.links { task[kind] = linked(task, kind).filter { !isHidden($0) } }
        if isHidden(task["parentId"]) { task["parentId"] = NSNull() }
        return task
    }
    private func isHidden(_ id: Any?) -> Bool { (id as? String).map { trashed.contains(UUID(uuidString: $0)!) } == true }
    /// Links to these stay, but are not sent.
    private(set) var trashed: Set<UUID> = []
    func trash(team: UUID) async throws -> TeamTrash {
        let newest = trashed.sorted { changed[$0]! > changed[$1]! }
        return try decode(["hasMore": false, "tasks": newest.map { tasks[$0]!.merging(["trashedAt": "2026-02-01T10:00:00Z"]) { $1 } }])
    }
    func eraseTask(team: UUID, id: UUID) async throws {
        guard tasks[id] != nil else { throw reject(404) }
        guard trashed.remove(id) != nil else { throw WorkspaceError(inputRejected: true, status: 409, message: "Move this task to the trash before deleting it.") }
        tasks[id] = nil
        for other in tasks.keys {
            if tasks[other]!["parentId"] as? String == id.uuidString { tasks[other]!["parentId"] = NSNull() }
            tasks[other]!["blockedBy"] = (tasks[other]!["blockedBy"] as! [String]).filter { $0 != id.uuidString }
        }
        record(id)
    }
    func restoreTask(team: UUID, id: UUID) async throws -> TeamTask {
        guard trashed.remove(id) != nil else { throw reject(404) }
        record(id)
        for (other, task) in tasks where task["parentId"] as? String == id.uuidString || Self.links.contains(where: { linked(task, $0).contains(id.uuidString) }) { record(other) }
        return try decode(full(id)!)
    }
    func linkPullRequest(team: UUID, task: UUID, url: String) async throws -> TeamTask {
        guard let number = URL(string: url).flatMap({ Int($0.lastPathComponent) }), pullRequests[number] != nil, tasks[task] != nil else { throw reject(404) }
        linked[task, default: []].insert(number)
        record(task)
        return try decode(full(task)!)
    }
    func unlinkPullRequest(team: UUID, task: UUID, _ pullRequest: TaskPullRequest) async throws {
        guard linked[task]?.remove(pullRequest.number) != nil else { throw reject(404) }
        record(task)
    }

    /// Whether an app sent `dueAt`, which can be another day for a teammate.
    private(set) var gotMoment = false
    func field(_ name: String, of id: UUID) -> String? { tasks[id]?[name] as? String }
    private func note(_ fields: [String: Any]) { gotMoment = gotMoment || fields["dueAt"] != nil }

    private func record(_ id: UUID) { cursor += 1; changed[id] = cursor }
    private func reject(_ status: Int) -> WorkspaceError { WorkspaceError(inputRejected: true, status: status, message: "Check the fields and try again.") }
    private func decode<T: Decodable>(_ value: Any) throws -> T {
        try TeamChanges.decoder.decode(T.self, from: JSONSerialization.data(withJSONObject: value))
    }
    private static let links = ["blockedBy", "relatesTo", "duplicates"]
    private func linked(_ task: [String: Any], _ kind: String) -> [String] { task[kind] as? [String] ?? [] }
    /// Two tasks have one relation, so a new link takes the place of the one on the other task.
    private func replaceLinks(of id: UUID, before: [String: Any]?, _ task: inout [String: Any]) {
        for kind in Self.links {
            for other in linked(task, kind) where before.map({ linked($0, kind).contains(other) }) != true {
                for rest in Self.links where rest != kind { task[rest] = linked(task, rest).filter { $0 != other } }
                let other = UUID(uuidString: other)!
                for rest in Self.links { tasks[other]![rest] = linked(tasks[other]!, rest).filter { $0 != id.uuidString } }
                record(other)
            }
        }
    }
    private func checkParent(_ task: [String: Any], id: UUID) throws {
        func refuse(_ message: String) -> WorkspaceError { WorkspaceError(inputRejected: true, status: 400, message: message) }
        let story = task["type"] as? String == "story"
        let parent = (task["parentId"] as? String).flatMap(UUID.init(uuidString:))
        if story, parent != nil { throw refuse("A story has no parent. Link it to the other task instead.") }
        if !story, tasks.contains(where: { !trashed.contains($0.key) && $0.value["parentId"] as? String == id.uuidString }) {
            throw refuse("This has sub-items, so it must be a story without a parent. Move them to another story first.")
        }
        if let parent, tasks[parent]?["type"] as? String != "story" { throw refuse("Only a story can have sub-items.") }
        var seen = Set<String>(), next = linked(task, "blockedBy")
        while let blocker = next.popLast() {
            if blocker == id.uuidString { throw refuse("This relation would create a circular task hierarchy or dependency.") }
            if seen.insert(blocker).inserted, let task = tasks[UUID(uuidString: blocker)!] { next += linked(task, "blockedBy") }
        }
    }
    private func check(_ task: [String: Any], id: UUID) throws {
        if let person = task["assigneeId"] as? String, person != tasks[id]?["assigneeId"] as? String, !people.contains(where: { $0.id.uuidString == person }) {
            throw WorkspaceError(inputRejected: true, status: 400, message: "Choose an assignee from this team.")
        }
        if let cycle = task["cycleId"] as? String, plans["cycle"]?[UUID(uuidString: cycle)!] == nil {
            throw WorkspaceError(inputRejected: true, status: 400, message: "Choose a cycle from this team.")
        }
        let title = task["title"] as? String ?? ""
        let linked = Self.links.flatMap { self.linked(task, $0) } + [task["parentId"] as? String].compactMap { $0 }
        guard !title.trimmingCharacters(in: .whitespaces).isEmpty, title.count <= 500, columns.contains(where: { $0["id"] as? String == task["statusId"] as? String }),
              linked.allSatisfy({ $0 != id.uuidString && tasks[UUID(uuidString: $0)!] != nil }) else { throw reject(400) }
    }
    func changes(team: UUID, after: Int) async throws -> TeamChanges {
        guard after <= cursor else { throw reject(409) }
        let all = changed.filter { $0.value > after }.sorted { $0.value < $1.value }
        let page = all.prefix(3)
        return try decode(["cursor": page.last?.value ?? after, "hasMore": all.count > 3, "changes": page.map { id, _ -> [String: Any] in
            if let kind = planKinds[id] { return ["kind": kind, "id": id.uuidString].merging(plans[kind]?[id].map { [kind: $0] } ?? [:]) { $1 } }
            if id == columnsChanged { return ["kind": "status", "id": team.uuidString, "status": ["statuses": columns]] }
            return ["kind": "task", "id": id.uuidString].merging(full(id).map { ["task": $0] } ?? [:]) { $1 }
        }])
    }
    func createTask(team: UUID, id: UUID, fields: [String: Any]) async throws -> TeamTask {
        note(fields)
        guard changed[id] == nil else { throw reject(409) }
        var fields = ["description": "", "type": "task", "priority": 0, "labels": [String]()].merging(fields) { $1 }
        try check(fields, id: id)
        try checkParent(fields, id: id)
        try adopt(&fields)
        lastNumber += 1
        tasks[id] = fields.merging(["id": id.uuidString, "ticketNumber": lastNumber, "version": 1, "createdAt": "2026-01-01T10:00:00.123456Z"]) { $1 }
        tasks[id]!["createdBy"] = creator?.uuidString
        setTimes(&tasks[id]!)
        descriptionVersions[id] = 1
        record(id)
        return try decode(full(id)!)
    }
    func updateTask(team: UUID, id: UUID, fields: [String: Any]) async throws -> TeamTask {
        note(fields)
        guard var task = tasks[id], !trashed.contains(id) else { throw reject(404) }
        let hidden = Self.links.map { ($0, linked(task, $0).filter(isHidden)) }, parent = task["parentId"]
        let version = task["version"] as! Int + 1
        if let text = fields["description"] as? String, text != task["description"] as? String {
            guard let base = fields["baseVersion"] as? Int else { throw reject(400) }
            guard base >= descriptionVersions[id]! else { throw reject(412) }
            descriptionVersions[id] = version
        }
        task.merge(fields.filter { $0.key != "baseVersion" }) { $1 }
        // An edit cannot remove what the app was not shown.
        for (kind, rest) in hidden { if let shown = fields[kind] as? [String] { task[kind] = shown + rest } }
        if fields["parentId"] is NSNull, isHidden(parent) { task["parentId"] = parent }
        try check(task, id: id)
        let saved = tasks
        replaceLinks(of: id, before: tasks[id], &task)
        do {
            try checkParent(task, id: id)
        } catch {
            tasks = saved
            throw error
        }
        try adopt(&task)
        task["version"] = version
        setTimes(&task)
        tasks[id] = task
        record(id)
        return try decode(full(id)!)
    }
    func deleteTask(team: UUID, id: UUID) async throws {
        guard tasks[id] != nil, trashed.insert(id).inserted else { throw reject(404) }
        record(id)
    }
}

/// One Mac's connection, which can drop before or after the server has saved.
final class UnreliableTeamAPI: TeamTaskAPI {
    let server: TeamTaskAPI
    var offline = false
    /// Reads still work, as when the connection drops in between.
    var refusesWrites = false
    var loseNextResponse = false
    var writes = 0
    var beforeWrite: (() async -> Void)?
    var me: UUID?
    init(_ server: TeamTaskAPI) { self.server = server }

    private func write<T>(_ body: () async throws -> T) async throws -> T {
        if offline || refusesWrites { throw URLError(.cannotConnectToHost) }
        if let beforeWrite { self.beforeWrite = nil; await beforeWrite() }
        writes += 1
        let result = try await body()
        if loseNextResponse { loseNextResponse = false; throw URLError(.networkConnectionLost) }
        return result
    }
    func statuses(team: UUID) async throws -> [TaskBoardStatus] {
        if offline { throw URLError(.cannotConnectToHost) }
        return try await server.statuses(team: team)
    }
    func plan(team: UUID) async throws -> TeamPlan {
        if offline { throw URLError(.cannotConnectToHost) }
        return try await server.plan(team: team)
    }
    func members(team: UUID) async throws -> [OrganizationMember] {
        if offline { throw URLError(.cannotConnectToHost) }
        return try await server.members(team: team).map {
            OrganizationMember(userId: $0.userId, role: $0.role, joinedAt: $0.joinedAt, isCurrentUser: $0.userId == me, name: $0.name, email: $0.email)
        }
    }
    func changes(team: UUID, after: Int) async throws -> TeamChanges {
        if offline { throw URLError(.cannotConnectToHost) }
        return try await server.changes(team: team, after: after)
    }
    func createTask(team: UUID, id: UUID, fields: [String: Any]) async throws -> TeamTask {
        try await write { try await server.createTask(team: team, id: id, fields: fields) }
    }
    func updateTask(team: UUID, id: UUID, fields: [String: Any]) async throws -> TeamTask {
        try await write { try await server.updateTask(team: team, id: id, fields: fields) }
    }
    func deleteTask(team: UUID, id: UUID) async throws {
        try await write { try await server.deleteTask(team: team, id: id) }
    }
    func trash(team: UUID) async throws -> TeamTrash {
        if offline { throw URLError(.cannotConnectToHost) }
        return try await server.trash(team: team)
    }
    func eraseTask(team: UUID, id: UUID) async throws {
        try await write { try await server.eraseTask(team: team, id: id) }
    }
    func restoreTask(team: UUID, id: UUID) async throws -> TeamTask {
        try await write { try await server.restoreTask(team: team, id: id) }
    }
    func linkPullRequest(team: UUID, task: UUID, url: String) async throws -> TeamTask {
        try await write { try await server.linkPullRequest(team: team, task: task, url: url) }
    }
    func unlinkPullRequest(team: UUID, task: UUID, _ pullRequest: TaskPullRequest) async throws {
        try await write { try await server.unlinkPullRequest(team: team, task: task, pullRequest) }
    }
}

@MainActor
final class TestMac {
    let root: URL, team: WorkspaceTeam, api: UnreliableTeamAPI
    private(set) var store: Store
    private(set) var sync: TeamTaskSync
    init(_ root: URL, _ team: WorkspaceTeam, _ server: TeamTaskAPI) {
        self.root = root; self.team = team; api = UnreliableTeamAPI(server)
        store = Store(root: root, teamKey: team.ticketKey); store.load()
        sync = TeamTaskSync(store: store, team: team, api: api)
    }
    func relaunch() {
        sync.stop()
        store = Store(root: root, teamKey: team.ticketKey); store.load()
        sync = TeamTaskSync(store: store, team: team, api: api)
    }
    @discardableResult
    func run() async -> TeamTaskSync.Outcome? { try? await sync.run() }
    func task(_ id: UUID) -> TaskItem? { store.tasks.first { $0.id == id } }
    func edit(_ id: UUID, _ change: (inout TaskItem) -> Void) {
        var task = task(id)!
        change(&task)
        store.update(task)
    }
    /// A column from before teams shared them, which only this Mac knows.
    static func addLocalColumn(_ name: String, to root: URL) -> TaskBoardStatus {
        let column = TaskBoardStatus(id: UUID().uuidString.lowercased(), name: name, category: .inProgress)
        var workspace = TaskWorkspace()
        workspace.statuses.insert(column, at: 3)
        try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try! JSONEncoder().encode(workspace).write(to: root.appendingPathComponent("task-workspace.json"))
        return column
    }
    /// What teammates should agree on.
    var board: [String] {
        store.manuallyOrderedTasks.map { task in
            "\(task.ticketID) \(task.label) \(task.meta) \(store.status(for: task).category) \(task.taskType) \(task.taskPriority) \(task.project ?? "") "
                + "\(task.labels ?? []) \(task.dueDate.map { CalendarDay($0).text } ?? "") \(task.estimate ?? 0) \(task.parentID?.uuidString ?? "") \([task.blockedBy, task.relatedTo, task.duplicateOf].map { ($0 ?? []).map(\.uuidString).sorted() })"
        }
    }
}

@MainActor
func teamTaskSyncTests() async {
    Check.suite("Team board ranks") {
        let ids = (0..<40).map { _ in UUID() }
        var order = ids, ranks = TeamRank.assign(order, keeping: [:]), valid = true, fewest = true
        func sorted() -> Bool { zip(order, order.dropFirst()).allSatisfy { ranks[$0]! < ranks[$1]! } }
        valid = sorted()
        for step in 0..<600 {
            let id = order.remove(at: (step * 7) % order.count)
            order.insert(id, at: step % 3 == 0 ? 0 : (step * 11) % (order.count + 1))
            let next = TeamRank.assign(order, keeping: ranks)
            fewest = fewest && next.filter { ranks[$0.key] != $0.value }.count <= 1
            ranks = next
            valid = valid && sorted() && ranks.values.allSatisfy { $0.range(of: "^[0-9A-Za-z]{1,64}$", options: .regularExpression) != nil }
        }
        Check.expect(valid, "ranks follow the board through 600 moves")
        Check.expect(fewest, "moving one card changes one rank")
        order = Array(ids.prefix(3)); ranks = TeamRank.assign(order, keeping: [:])
        for _ in 0..<500 {
            let id = UUID()
            order.insert(id, at: 1); ranks = TeamRank.assign(order, keeping: ranks)
        }
        Check.expect(sorted() && ranks.values.allSatisfy { $0.count <= 64 }, "500 cards added to one gap still fit")
        let tied = TeamRank.assign([ids[0], ids[1]], keeping: [ids[0]: "V00000", ids[1]: "V00000"])
        Check.expect(tied[ids[0]]! < tied[ids[1]]!, "two cards given the same rank are separated")
    }
    let team = WorkspaceTeam(id: UUID(), name: "Platform", ticketKey: "PLAT")
    let server = FakeTeamServer()
    await syncScenarios("in-memory server", team: team, first: server, second: server)
    await statusScenarios("in-memory server", team: team, owner: server, member: server)
    let links = FakeTeamServer()
    await linkScenarios("in-memory server", team: team, first: links, second: links)
    let other = FakeTeamServer()
    await pullRequestScenarios("in-memory server", team: team, first: other, second: other) { task, number, state, review in
        other.deliver(task.id, number, state, review)
    }
    Check.suite("Pull request names and states") {
        let branches = ["Member directory": "feature/plat-42-member-directory", "Réparer l’équipe!": "feature/plat-42-reparer-l-equipe",
                        "设计": "feature/plat-42", "  a/b..c~^: ": "feature/plat-42-a-b-c"]
        Check.expect(branches.allSatisfy { TaskPullRequest.branch(ticketID: "PLAT-42", title: $0.key) == $0.value }, "branch names are safe to use in Git")
        let long = TaskPullRequest.branch(ticketID: "PLAT-42", title: String(repeating: "word ", count: 80))
        Check.expect(long.count < 70 && long.hasSuffix("-word"), "a long title gives a short branch name that ends on a whole word")
        func item(_ state: String, _ review: String, url: String = "https://github.com/studio/app/pull/7") -> TaskPullRequest {
            TaskPullRequest(repositoryId: 7, repository: "studio/app", number: 7, title: "", url: url, state: state, review: review)
        }
        Check.equal([item("open", "none"), item("open", "approved"), item("open", "changes_requested"), item("draft", "approved"),
                     item("merged", "changes_requested"), item("closed", "approved")].map(\.status.label),
                    ["In review", "Approved", "Changes requested", "Draft", "Merged", "Closed"], "state and review give one label")
        Check.expect(item("open", "none").page != nil && ["file:///etc/hosts", "http://github.com/a", "https://github.com.evil.test/a", "javascript:1"]
            .allSatisfy { item("open", "none", url: $0).page == nil }, "only GitHub pages open")
    }
}

/// Also called with two devices on a disposable server.
@MainActor
func syncScenarios(_ name: String, team: WorkspaceTeam, first: TeamTaskAPI, second: TeamTaskAPI) async {
    Check.suite("Team task sync — \(name)") {}
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FoglioSync-\(UUID())")
    defer { try? FileManager.default.removeItem(at: folder) }
    let rootA = folder.appendingPathComponent("a"), rootB = folder.appendingPathComponent("b")

    // A library from before sync, with the numbers and details it already had.
    let due = Date(timeIntervalSince1970: 1_800_000_000)
    var story = TaskItem(label: "Search", meta: "Plan **it**", ticketNumber: 1, priority: .high, project: "App", labels: ["ui", "core"], type: .story)
    story.assignee = "Mira"; story.lane = Lane("Review")
    var child = TaskItem(label: "Index", ticketNumber: 3, dueDate: due.addingTimeInterval(0.5), estimate: 2, parentID: story.id, type: .task)
    var bug = TaskItem(label: "Crash", done: true, completedAt: due, ticketNumber: 2, type: .bug)
    child.blockedBy = [bug.id]
    (story.ticketKey, child.ticketKey, bug.ticketKey) = (team.ticketKey, team.ticketKey, team.ticketKey)
    try! FileManager.default.createDirectory(at: rootA, withIntermediateDirectories: true)
    let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
    try! encoder.encode([child, story, bug]).write(to: rootA.appendingPathComponent("tasks.json"))
    let column = TestMac.addLocalColumn("Design", to: rootA)
    let a = TestMac(rootA, team, first), b = TestMac(rootB, team, second)
    a.store.setStatus(taskId: story.id, statusID: column.id)
    a.store.placeTask(taskId: bug.id, statusID: "done")
    let before = a.board

    a.api.offline = true
    Check.expect(await a.run() == nil && a.board == before, "an unreachable server changes nothing here")
    a.api.offline = false
    await a.run()
    Check.equal(a.board, before, "existing tasks upload with the same numbers, order, details and relations")
    Check.expect(a.task(story.id)?.assignee == "Mira" && a.task(story.id)?.lane == Lane("Review")
        && a.task(bug.id)?.completedAt == due, "details the server does not store stay on this Mac")
    Check.expect(a.task(story.id)?.statusID == "in_progress" && !a.store.statuses.contains(column), "a column that only this Mac had gives way to the team's")
    await b.run()
    Check.equal(b.board, a.board, "a teammate's Mac shows the same board")
    let writes = a.api.writes
    await a.run(); a.relaunch(); await a.run()
    Check.equal(a.api.writes, writes, "nothing is sent again without a change, even after a relaunch")

    func settle() async { await a.run(); await b.run(); await a.run(); await b.run() }

    a.edit(story.id) { $0.label = "Search v2" }
    b.edit(story.id) { $0.priority = .low; $0.project = nil }
    b.store.setStatus(taskId: story.id, statusID: "done")
    await settle()
    Check.expect(a.board == b.board && a.task(story.id)?.label == "Search v2" && a.task(story.id)?.taskPriority == .low
        && a.task(story.id)?.project == nil && a.task(story.id)?.done == true, "edits to different fields are both kept, including a cleared one")

    a.api.offline = true
    let draft = TaskItem(label: "Made offline")
    a.store.addTask(draft)
    Check.equal(a.task(draft.id)?.ticketID, team.ticketKey + "-?", "a task made offline waits for its number")
    await a.run(); a.relaunch()
    Check.equal(a.task(draft.id)?.ticketID, team.ticketKey + "-?", "and still waits after a relaunch")
    b.store.addTask(TaskItem(label: "Made online"))
    await b.run()
    a.api.offline = false
    await settle()
    Check.expect(a.board == b.board && Set(a.store.tasks.map(\.ticketID)).count == a.store.tasks.count && !a.board.contains { $0.contains("?") },
                 "both tasks get their own number")

    a.store.placeTask(taskId: draft.id, statusID: "todo", relativeTo: child.id, after: true)
    b.store.placeTask(taskId: story.id, statusID: "done", relativeTo: bug.id, after: true)
    await settle()
    let order = a.store.manuallyOrderedTasks.map(\.id)
    Check.expect(a.board == b.board && order.firstIndex(of: draft.id)! > order.firstIndex(of: child.id)!
        && order.firstIndex(of: story.id)! > order.firstIndex(of: bug.id)!, "two people can reorder the board at once")

    a.edit(child.id) { $0.meta = "From A" }
    b.edit(child.id) { $0.meta = "From B"; $0.estimate = 5 }
    await a.run()
    let conflict = await b.run()?.conflict
    await a.run()
    let copy = conflict.flatMap { b.store.note(id: $0.noteID) }
    Check.expect(copy?.body == "From B" && copy?.title.hasPrefix(a.task(child.id)!.ticketID) == true, "the second description is kept in a note")
    Check.expect(a.board == b.board && b.task(child.id)?.meta == "From A" && a.task(child.id)?.estimate == 5, "the task keeps the first one and the other edits")

    a.api.beforeWrite = { b.edit(child.id) { $0.meta = "B was faster" }; await b.run() }
    a.edit(child.id) { $0.meta = "A was slower" }
    let raced = await a.run()?.conflict
    await settle()
    Check.expect(raced.flatMap { a.store.note(id: $0.noteID) }?.body == "A was slower" && a.board == b.board && a.task(child.id)?.meta == "B was faster",
                 "an edit that arrives just before sending is not overwritten")

    let notes = a.store.notes.count
    a.api.loseNextResponse = true
    a.edit(child.id) { $0.meta = "Sent once" }
    await a.run()
    a.edit(child.id) { $0.meta = "Sent once, then more" }
    await settle()
    Check.expect(a.store.notes.count == notes && a.board == b.board && b.task(child.id)?.meta == "Sent once, then more",
                 "a lost response does not look like a teammate's edit")
    let lost = TaskItem(label: "Lost response")
    a.store.addTask(lost)
    a.api.loseNextResponse = true
    await a.run()
    a.edit(lost.id) { $0.label = "Found again" }
    await settle()
    Check.expect(a.board == b.board && b.store.tasks.filter { $0.label == "Found again" }.count == 1 && b.task(lost.id) != nil, "nor does it create the task twice")

    a.store.editingTaskIds = [child.id]
    b.edit(child.id) { $0.label = "Changed elsewhere" }
    await b.run(); await a.run()
    Check.equal(a.task(child.id)?.label, "Index", "a task that is open here does not change under its editor")
    a.store.editingTaskIds = []
    await a.run()
    Check.equal(a.task(child.id)?.label, "Changed elsewhere", "and catches up once it closes")

    let long = TaskItem(label: String(repeating: "x", count: 501)), fine = TaskItem(label: "Fine")
    a.store.addTask(long); a.store.addTask(fine)
    let problem = await a.run()?.problem
    await b.run()
    Check.expect(problem != nil && b.task(fine.id) != nil && a.task(long.id) != nil, "one refused task is reported and does not hold up the others")
    a.store.deleteTask(id: long.id)

    b.store.deleteTask(id: story.id)
    await settle()
    Check.expect(a.task(story.id) == nil && a.task(child.id)?.parentID == nil && a.board == b.board, "a delete reaches the other Mac and clears its links")
    a.store.deleteTask(id: lost.id)
    let undone = TaskItem(id: lost.id, label: "Undo", ticketNumber: 1), number = b.task(lost.id)!.ticketID
    a.store.addTask(undone)
    await settle()
    Check.expect(b.task(lost.id)?.label == "Undo" && a.board == b.board, "an undo before syncing keeps the task")
    a.store.deleteTask(id: lost.id)
    await settle()
    a.store.addTask(undone)
    a.edit(fine.id) { $0.blockedBy = [lost.id] }
    await settle()
    Check.expect(b.task(lost.id)?.label == "Undo" && b.task(lost.id)?.ticketID == number && b.task(fine.id)?.blockedBy == [lost.id] && a.board == b.board,
                 "an undo after syncing brings the same task back, with its number")

    let full = b.board
    try! FileManager.default.removeItem(at: rootB.appendingPathComponent("tasks.json"))
    b.relaunch()
    Check.expect(b.store.tasks.isEmpty, "the test removed this Mac's tasks")
    await settle(); await settle()
    Check.expect(b.board == full && a.board == full, "a lost task file is restored and never deletes the team's tasks")

    a.edit(fine.id) { $0.label = "Newer"; $0.meta = "Newer text" }
    await a.run()
    try! Data("broken".utf8).write(to: rootB.appendingPathComponent("team-sync.json"))
    b.relaunch()
    await settle()
    Check.expect(a.task(fine.id)?.label == "Newer" && a.board == b.board, "a damaged sync file cannot bring back older values")

    a.api.beforeWrite = { a.sync.stop() }
    a.edit(fine.id) { $0.label = "Switched away" }
    let state = try? Data(contentsOf: rootA.appendingPathComponent("team-sync.json"))
    await a.run()
    Check.expect(state == (try? Data(contentsOf: rootA.appendingPathComponent("team-sync.json"))), "a request that ends after switching teams writes nothing")
    a.relaunch()
    await settle()
    Check.expect(b.task(fine.id)?.label == "Switched away" && a.board == b.board, "and the change still arrives next time")
}

@MainActor
func linkScenarios(_ name: String, team: WorkspaceTeam, first: TeamTaskAPI, second: TeamTaskAPI) async {
    Check.suite("Links between team tasks — \(name)") {}
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FoglioLinks-\(UUID())")
    defer { try? FileManager.default.removeItem(at: folder) }
    let a = TestMac(folder.appendingPathComponent("a"), team, first), b = TestMac(folder.appendingPathComponent("b"), team, second)
    func settle() async { await a.run(); await b.run(); await a.run(); await b.run() }
    func link(_ mac: TestMac, _ from: UUID, _ kind: TaskLinkKind?, _ to: UUID) {
        var task = mac.task(from)!, links = TaskLinks(of: task, among: mac.store.tasks)
        if let kind { links.set(kind, to) } else { links.remove(to) }
        let changed = try! links.apply(to: &task, among: mac.store.tasks)
        mac.store.update([task] + changed)
    }
    func seen(_ mac: TestMac, _ id: UUID) -> [TaskLinkKind: Set<UUID>] { TaskLinks(of: mac.task(id)!, among: mac.store.tasks).ids }

    let items = ["One", "Two", "Three", "Four"].map { TaskItem(label: "Link \($0)") }
    let (one, two, three, four) = (items[0].id, items[1].id, items[2].id, items[3].id)
    items.forEach(a.store.addTask)
    link(a, one, .relatesTo, two); link(a, one, .duplicates, three)
    await settle()
    Check.expect(seen(b, two) == [.relatesTo: [one]] && seen(b, three) == [.duplicatedBy: [one]] && a.board == b.board, "every kind of link reaches the other Mac")

    link(b, two, .blockedBy, one)
    await settle()
    Check.expect(seen(a, one) == [.blocks: [two], .duplicates: [three]] && a.board == b.board, "a new link replaces the old one from the other side")
    link(a, one, .blockedBy, two)
    await settle()
    Check.expect(seen(b, two) == [.blocks: [one]] && a.board == b.board, "blocking can be turned around")

    link(a, one, .relatesTo, two); link(b, one, .duplicates, two)
    await settle()
    Check.expect(seen(a, one)[.duplicates] == [two, three] && seen(a, one).count == 1 && a.board == b.board, "two people who link the same tasks end with one link")
    link(a, one, nil, two); link(a, one, nil, three)
    await settle()
    Check.expect(seen(b, one).isEmpty && a.board == b.board, "a removed link goes away everywhere")

    // The version before this one read past the links without keeping them.
    link(b, one, .relatesTo, two)
    await settle()
    let file = a.root.appendingPathComponent("team-sync.json")
    var json = try! JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
    json["format"] = nil
    json["confirmed"] = (json["confirmed"] as! [Any]).map { item -> Any in
        guard var item = item as? [String: Any], var fields = item["fields"] as? [String: Any] else { return item }
        fields["relatesTo"] = nil; fields["duplicates"] = nil
        item["fields"] = fields
        return item
    }
    try! JSONSerialization.data(withJSONObject: json).write(to: file)
    for id in [one, two] { a.edit(id) { $0.relatedTo = nil } }
    a.relaunch()
    link(a, three, .duplicates, four)
    await settle()
    Check.expect(seen(a, one) == [.relatesTo: [two]] && seen(b, three) == [.duplicates: [four]] && a.board == b.board, "updating the app brings earlier links and keeps the ones made here")
    link(a, one, nil, two); link(a, three, nil, four)
    await settle()

    // Each edit is fine here, and only the second one to arrive makes a circle.
    link(a, one, .blockedBy, two)
    await settle()
    link(b, two, .blockedBy, three)
    await b.run()
    link(a, three, .blockedBy, one)
    a.edit(three) { $0.priority = .urgent }
    let stale = b.board
    let undone = await a.run()?.undone
    Check.expect(undone?.contains("circular") == true && undone?.contains(a.task(three)!.ticketID) == true, "a refused link is explained with its ticket")
    Check.expect(a.task(three)?.blockedBy?.isEmpty != false && a.task(three)?.taskPriority == .urgent && b.board == stale, "only the link is undone, and the rest is sent")
    let quiet = await a.run()
    await settle()
    Check.expect(quiet?.undone == nil && quiet?.problem == nil && a.board == b.board, "it is said once")

    // The order in which tasks are sent must not decide whether an edit is accepted.
    var story = TaskItem(label: "Link story", type: .story), other = TaskItem(label: "Link other", type: .story)
    var child = TaskItem(label: "Link child")
    child.parentID = story.id
    [story, other, child].forEach(a.store.addTask)
    await settle()
    a.edit(child.id) { $0.parentID = other.id }
    a.edit(story.id) { $0.setType(.task) }
    let moved = await a.run()
    await settle()
    (story, other, child) = (b.task(story.id)!, b.task(other.id)!, b.task(child.id)!)
    Check.expect(moved?.undone == nil && moved?.problem == nil && story.taskType == .task && child.parentID == other.id && a.board == b.board,
                 "a story can become a task in the same sync that moves its last sub-item away")

    b.edit(other.id) { $0.label = "Link renamed" }
    b.edit(child.id) { $0.parentID = nil }
    b.edit(other.id) { $0.setType(.task) }
    await b.run()
    a.edit(two) { $0.parentID = other.id; $0.label = "Link moved" }
    a.api.beforeWrite = nil
    let refused = await a.run()
    await settle()
    Check.expect(refused?.problem == nil && a.task(two)?.parentID == nil && b.task(two)?.label == "Link moved" && a.board == b.board,
                 "a parent that is no longer a story is refused, and the new title is kept")
}

@MainActor
func pullRequestScenarios(_ name: String, team: WorkspaceTeam, first: TeamTaskAPI, second: TeamTaskAPI,
                          deliver: (TaskItem, _ number: Int, _ state: String, _ review: String) async -> Void) async {
    Check.suite("Linked pull requests — \(name)") {}
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FoglioPullRequests-\(UUID())")
    defer { try? FileManager.default.removeItem(at: folder) }
    let a = TestMac(folder.appendingPathComponent("a"), team, first), b = TestMac(folder.appendingPathComponent("b"), team, second)
    let search = TaskItem(label: "Search"), other = TaskItem(label: "Other")
    a.store.addTask(search); a.store.addTask(other)
    await a.run(); await b.run()
    func shown(_ mac: TestMac, _ id: UUID) -> [String] { (mac.store.pullRequests[id] ?? []).map { "\($0.name) \($0.status.label)" } }

    await deliver(a.task(search.id)!, 5, "open", "none")
    await a.run(); await b.run()
    Check.expect(shown(a, search.id) == ["studio/app #5 In review"] && shown(b, search.id) == shown(a, search.id) && shown(a, other.id).isEmpty,
                 "a pull request that names a task appears on every Mac")

    a.store.editingTaskIds = [search.id]
    b.edit(search.id) { $0.label = "Search members" }
    await b.run()
    await deliver(a.task(search.id)!, 5, "open", "changes_requested")
    await a.run()
    Check.expect(shown(a, search.id) == ["studio/app #5 Changes requested"] && a.task(search.id)?.label == "Search",
                 "an open task shows a new review without changing what is being edited")
    a.store.editingTaskIds = []
    await a.run()
    Check.equal(a.task(search.id)?.label, "Search members", "and gets the other changes once it closes")

    let link = "https://github.com/studio/app/pull/5"
    var refused = false
    do { try await a.sync.link("https://github.com/studio/app/pull/999", to: other.id) } catch { refused = (error as? WorkspaceError)?.status == 404 }
    Check.expect(refused && shown(a, other.id).isEmpty, "an unknown pull request is refused")
    try? await a.sync.link(link, to: other.id)
    Check.equal(shown(a, other.id), ["studio/app #5 Changes requested"], "a linked pull request appears at once")
    await b.run()
    Check.equal(shown(b, other.id), shown(a, other.id), "and reaches the other Mac")
    let item = b.store.pullRequests[search.id]![0]
    try? await b.sync.unlink(item, from: search.id)
    try? await a.sync.unlink(item, from: search.id)
    await a.run(); await b.run()
    Check.expect(shown(a, search.id).isEmpty && shown(b, search.id).isEmpty && !shown(b, other.id).isEmpty, "two people can unlink the same one")

    a.relaunch()
    Check.expect(!shown(a, other.id).isEmpty, "pull requests are shown before the server answers")
    let file = a.root.appendingPathComponent("team-sync.json")
    var json = try! JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
    json["pullRequests"] = nil
    try! JSONSerialization.data(withJSONObject: json).write(to: file)
    a.relaunch()
    a.edit(other.id) { $0.label = "Edited offline" }
    await a.run(); await b.run()
    Check.expect(!shown(a, other.id).isEmpty && b.task(other.id)?.label == "Edited offline",
                 "updating from the previous version finds earlier links and keeps unsent edits")
    a.store.deleteTask(id: other.id)
    await a.run(); await b.run()
    Check.expect(b.store.pullRequests[other.id] == nil, "a deleted task leaves nothing behind")
}
#endif
