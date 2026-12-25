#if FOGLIO_DEV
import Foundation
@testable import FoglioCore

/// The rules of the Go server that sync depends on. The same scenarios also run
/// against the real server when `FOGLIO_TEST_API_PORT` is set.
final class FakeTeamServer: TeamTaskAPI {
    private var tasks: [UUID: [String: Any]] = [:]
    private var changed: [UUID: Int] = [:]
    private var descriptionVersions: [UUID: Int] = [:]
    private var cursor = 0, lastNumber = 0

    private func record(_ id: UUID) { cursor += 1; changed[id] = cursor }
    private func reject(_ status: Int) -> WorkspaceError { WorkspaceError(inputRejected: true, status: status, message: "Check the fields and try again.") }
    private func decode<T: Decodable>(_ value: Any) throws -> T {
        try TeamChanges.decoder.decode(T.self, from: JSONSerialization.data(withJSONObject: value))
    }
    private func check(_ task: [String: Any], id: UUID) throws {
        let title = task["title"] as? String ?? ""
        let linked = (task["blockedBy"] as? [String] ?? []) + [task["parentId"] as? String].compactMap { $0 }
        guard !title.trimmingCharacters(in: .whitespaces).isEmpty, title.count <= 500,
              linked.allSatisfy({ $0 != id.uuidString && tasks[UUID(uuidString: $0)!] != nil }) else { throw reject(400) }
    }
    func changes(team: UUID, after: Int) async throws -> TeamChanges {
        guard after <= cursor else { throw reject(409) }
        let all = changed.filter { $0.value > after }.sorted { $0.value < $1.value }
        let page = all.prefix(3)
        return try decode(["cursor": page.last?.value ?? after, "hasMore": all.count > 3, "changes": page.map { id, _ -> [String: Any] in
            ["kind": "task", "id": id.uuidString].merging(tasks[id].map { ["task": $0] } ?? [:]) { $1 }
        }])
    }
    func createTask(team: UUID, id: UUID, fields: [String: Any]) async throws -> TeamTask {
        guard changed[id] == nil else { throw reject(409) }
        try check(fields, id: id)
        lastNumber += 1
        tasks[id] = fields.merging(["id": id.uuidString, "ticketNumber": lastNumber, "version": 1, "createdAt": "2026-01-01T10:00:00.123456Z"]) { $1 }
        if fields["statusId"] as? String == "done" { tasks[id]!["completedAt"] = "2026-01-02T10:00:00Z" }
        descriptionVersions[id] = 1
        record(id)
        return try decode(tasks[id]!)
    }
    func updateTask(team: UUID, id: UUID, fields: [String: Any]) async throws -> TeamTask {
        guard var task = tasks[id] else { throw reject(404) }
        let version = task["version"] as! Int + 1
        if let text = fields["description"] as? String, text != task["description"] as? String {
            guard let base = fields["baseVersion"] as? Int else { throw reject(400) }
            guard base >= descriptionVersions[id]! else { throw reject(412) }
            descriptionVersions[id] = version
        }
        task.merge(fields.filter { $0.key != "baseVersion" }) { $1 }
        try check(task, id: id)
        task["version"] = version
        tasks[id] = task
        record(id)
        return try decode(task)
    }
    func deleteTask(team: UUID, id: UUID) async throws {
        guard tasks.removeValue(forKey: id) != nil else { throw reject(404) }
        for other in tasks.keys where tasks[other]!["parentId"] as? String == id.uuidString { tasks[other]!["parentId"] = NSNull() }
        for other in tasks.keys { tasks[other]!["blockedBy"] = (tasks[other]!["blockedBy"] as! [String]).filter { $0 != id.uuidString } }
        record(id)
    }
}

/// One Mac's connection, which can drop before or after the server has saved.
final class UnreliableTeamAPI: TeamTaskAPI {
    let server: TeamTaskAPI
    var offline = false
    var loseNextResponse = false
    var writes = 0
    var beforeWrite: (() async -> Void)?
    init(_ server: TeamTaskAPI) { self.server = server }

    private func write<T>(_ body: () async throws -> T) async throws -> T {
        if offline { throw URLError(.cannotConnectToHost) }
        if let beforeWrite { self.beforeWrite = nil; await beforeWrite() }
        writes += 1
        let result = try await body()
        if loseNextResponse { loseNextResponse = false; throw URLError(.networkConnectionLost) }
        return result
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
}

@MainActor
private final class TestMac {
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
    /// What teammates should agree on.
    var board: [String] {
        store.manuallyOrderedTasks.map { task in
            "\(task.ticketID) \(task.label) \(task.meta) \(store.status(for: task).category) \(task.taskType) \(task.taskPriority) \(task.project ?? "") "
                + "\(task.labels ?? []) \(task.dueDate?.timeIntervalSince1970 ?? 0) \(task.estimate ?? 0) \(task.parentID?.uuidString ?? "") \((task.blockedBy ?? []).map(\.uuidString).sorted())"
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
    let a = TestMac(rootA, team, first), b = TestMac(rootB, team, second)
    let column = try! a.store.addStatus(name: "Design", category: .inProgress)
    a.store.setStatus(taskId: story.id, statusID: column.id)
    a.store.placeTask(taskId: bug.id, statusID: "done")
    let before = a.board

    a.api.offline = true
    Check.expect(await a.run() == nil && a.board == before, "an unreachable server changes nothing here")
    a.api.offline = false
    await a.run()
    Check.equal(a.board, before, "existing tasks upload with the same numbers, order, details and relations")
    Check.expect(a.task(story.id)?.assignee == "Mira" && a.task(story.id)?.lane == Lane("Review") && a.task(story.id)?.statusID == column.id
        && a.task(bug.id)?.completedAt == due, "details the server does not store stay on this Mac")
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
    let undone = TaskItem(id: lost.id, label: "Undo", ticketNumber: 1)
    a.store.addTask(undone)
    await settle()
    Check.expect(b.task(lost.id)?.label == "Undo" && a.board == b.board, "an undo before syncing keeps the task")
    a.store.deleteTask(id: lost.id)
    await settle()
    a.store.addTask(undone)
    a.edit(fine.id) { $0.blockedBy = [lost.id] }
    await settle(); await settle()
    let restored = b.store.tasks.first { $0.label == "Undo" }
    Check.expect(restored != nil && restored?.id != lost.id && b.task(fine.id)?.blockedBy == [restored!.id] && a.board == b.board,
                 "an undo after syncing brings the task and its links back under a new ID")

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
#endif
