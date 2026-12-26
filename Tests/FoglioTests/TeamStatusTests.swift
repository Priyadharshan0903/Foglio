#if FOGLIO_DEV
import Foundation
@testable import FoglioCore

@MainActor
func teamStatusTests() async {
    Check.suite("Team statuses") {}
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FoglioStatuses-\(UUID())")
    defer { try? FileManager.default.removeItem(at: folder) }
    let team = WorkspaceTeam(id: UUID(), name: "Platform", ticketKey: "PLAT")
    func mac(_ name: String, _ server: FakeTeamServer) -> TestMac { TestMac(folder.appendingPathComponent(name), team, server) }
    func column(_ id: String, _ name: String, _ category: String, color: Any = NSNull()) -> [String: Any] {
        ["id": id, "name": name, "category": category, "color": color]
    }
    func shown(_ mac: TestMac, _ id: UUID) -> String { mac.task(id).map { mac.store.status(for: $0).name } ?? "gone" }

    let sample = ##"{"statuses":[{"id":"todo","name":"Next","category":"todo"},{"id":"a","name":"Later","category":"someday","color":"#12ab9F"},{"id":"b","name":"Canceled","category":"canceled","color":null}]}"##
    let list = try? JSONDecoder().decode(TeamStatuses.self, from: Data(sample.utf8)).list
    Check.expect(list?.map(\.category) == [.todo, .todo, .canceled] && list?.map(\.color) == [nil, "#12ab9F", nil],
                 "a category from a newer server shows as open work and does not hide the others")
    Check.expect(Shade.hex(list![1].vivid(.light)) == 0x12AB9F && list![2].vivid(.light) == TaskWorkflow.canceled.color(.light), "a column has the team's color, or that of its category")
    let feed = ##"{"cursor":5,"hasMore":false,"changes":[{"kind":"cycle","id":7,"cycle":{}},{"kind":"reaction"},{"kind":"status","id":"\##(team.id)","status":\##(sample)}]}"##
    let changes = try? TeamChanges.decoder.decode(TeamChanges.self, from: Data(feed.utf8)).changes
    if changes?.count == 3, case .other = changes![0], case .other = changes![1], case .statuses(let sent) = changes![2] {
        Check.equal(sent.map(\.id), ["todo", "a", "b"], "the change feed can carry the whole list, and unknown kinds are ignored")
    } else { Check.expect(false, "the change feed can carry the whole list, and unknown kinds are ignored") }

    // An older server changes the list without saying so.
    let server = FakeTeamServer()
    let a = mac("a", server), b = mac("b", server)
    let search = TaskItem(label: "Search"), other = TaskItem(label: "Other")
    a.store.addTask(search); a.store.addTask(other)
    await a.run(); await b.run()
    server.columns.insert(column("review", "In review", "inProgress"), at: 3)
    a.relaunch()
    await a.run()
    a.store.setStatus(taskId: search.id, statusID: "review")
    await a.run()
    let reads = server.statusReads, writes = b.api.writes
    await b.run(); await a.run()
    Check.expect(shown(a, search.id) == "In review" && shown(b, search.id) == "In review" && b.api.writes == writes,
                 "a move to a status the other Mac has not loaded stays, and loads the list again")
    Check.equal(server.statusReads, reads + 1, "the list is read once for it")
    b.edit(search.id) { $0.label = "Search v2" }
    await b.run(); await a.run()
    Check.expect(shown(a, search.id) == "In review" && a.task(search.id)?.label == "Search v2" && a.board == b.board, "and stays after the other Mac edits the title")

    server.columns.append(column("qa", "Testing", "done")); server.unlisted = "qa"
    let c = mac("c", server)
    a.relaunch(); server.unlisted = nil; await a.run(); server.unlisted = "qa"
    a.store.setStatus(taskId: search.id, statusID: "qa"); a.store.setStatus(taskId: other.id, statusID: "review")
    await a.run(); await b.run(); await c.run()
    let sent = b.api.writes + c.api.writes
    Check.expect(b.task(search.id)?.statusID == "qa" && shown(b, search.id) == "Done" && shown(c, search.id) == "Done" && c.task(search.id)?.completedAt == Date(timeIntervalSince1970: 1_767_348_000),
                 "until a status is in the list, its task shows in the built-in column it belongs to")
    b.edit(search.id) { $0.label = "Search v3" }
    b.store.placeTask(taskId: search.id, statusID: "done")
    b.store.setStatus(taskId: search.id, statusID: "done")
    b.relaunch()
    await b.run(); await a.run(); await c.run(); await b.run()
    Check.expect(shown(a, search.id) == "Testing" && b.task(search.id)?.statusID == "qa" && a.task(search.id)?.label == "Search v3" && b.api.writes + c.api.writes == sent + 1,
                 "editing, reordering or choosing its column there sends no status")
    server.unlisted = nil; server.announceColumns()
    await b.run(); await c.run()
    Check.expect(shown(b, search.id) == "Testing" && shown(c, search.id) == "Testing", "and it moves over once the list has the status")
    server.unlisted = "qa"
    b.relaunch(); await b.run()
    b.store.setStatus(taskId: search.id, statusID: "todo")
    await b.run(); server.unlisted = nil; await a.run()
    Check.equal(shown(a, search.id), "To do", "moving such a task on purpose is still sent")

    server.columns = [column("todo", "Next up", "todo"), column("done", "Shipped", "done"), column("backlog", "Ideas", "backlog"),
                      column("review", "Peer review", "inProgress"), column("in_progress", "Doing", "inProgress"), column("no", "Canceled", "canceled"), column("new", "Someday", "someday")]
    server.announceColumns()
    await a.run(); await b.run()
    let names = ["Next up", "Shipped", "Ideas", "Peer review", "Doing", "Canceled", "Someday"]
    Check.expect(a.store.statuses.map(\.name) == names && b.store.statuses == a.store.statuses, "new names and a new order arrive with the other changes")
    a.store.setStatus(taskId: search.id, statusID: "no"); a.store.setStatus(taskId: other.id, statusID: "new")
    await a.run(); await b.run()
    Check.expect(shown(b, search.id) == "Canceled" && b.task(search.id)?.done == true && shown(b, other.id) == "Someday" && b.task(other.id)?.done == false,
                 "canceled work is closed on every Mac, and an unknown category stays open")
    a.store.setStatus(taskId: other.id, statusID: "review")
    await a.run(); await b.run()

    b.api.offline = true
    b.relaunch()
    let edits = b.api.writes
    Check.expect(await b.run() == nil && b.store.statuses.map(\.name) == names && shown(b, other.id) == "Peer review", "the last list still shows offline, also after a relaunch")
    b.store.setStatus(taskId: other.id, statusID: "new")
    server.deleteColumn("review", movingTo: "in_progress")
    await a.run()
    Check.expect(shown(a, other.id) == "Doing" && !a.store.statuses.contains { $0.id == "review" }, "tasks of a deleted status go where the server put them")
    b.api.offline = false
    await b.run(); await a.run()
    Check.expect(shown(a, other.id) == "Someday" && b.api.writes == edits + 1, "a move made offline is still sent")

    b.api.offline = true
    b.store.setStatus(taskId: other.id, statusID: "in_progress"); await b.run()
    b.store.setStatus(taskId: other.id, statusID: "new")
    server.columns.removeAll { $0["id"] as? String == "new" }
    server.announceColumns()
    b.edit(search.id) { $0.label = "Search v4" }
    b.api.offline = false
    let problem = await b.run()?.problem
    Check.expect(problem == nil, "a status that was deleted meanwhile is not sent")

    let refused = [a.store.failure { _ = try a.store.addStatus(name: "Mine", category: .todo) }, a.store.failure { try a.store.updateStatus(id: "todo", name: "Mine") },
                   a.store.failure { try a.store.deleteStatus(id: "no", movingTasksTo: "done") }]
    Check.expect(!a.store.canEditStatuses && refused.allSatisfy { $0 != nil } && !a.store.statuses.contains { $0.name == "Mine" }, "nobody can change the columns on one Mac")

    await localColumns(team, folder)
}

/// Columns that someone added on one Mac before the app read the team's list.
@MainActor
private func localColumns(_ team: WorkspaceTeam, _ folder: URL) async {
    let server = FakeTeamServer()
    let root = folder.appendingPathComponent("local")
    let design = TestMac.addLocalColumn("Design", to: root)
    let mate = TestMac(folder.appendingPathComponent("mate"), team, server)
    let tasks = ["One", "Two", "Three", "Four"].map { TaskItem(label: $0) }
    for task in tasks { mate.store.addTask(task); mate.store.setStatus(taskId: task.id, statusID: "in_progress") }
    mate.store.setStatus(taskId: tasks[3].id, statusID: "todo")
    await mate.run()
    let mac = TestMac(root, team, server)
    await mac.run()

    // The library as the old version left it: the server has the built-in status.
    var workspace = mac.store.taskWorkspace
    workspace.statuses = [TaskBoardStatus(id: "done", name: "Finished", category: .done), design] + workspace.statuses.filter { $0.id != "done" }
    var old = mac.store.tasks
    for i in old.indices where [tasks[0].id, tasks[2].id].contains(old[i].id) { old[i].place(in: design) }
    let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
    try! encoder.encode(workspace).write(to: root.appendingPathComponent("task-workspace.json"))
    try! encoder.encode(old).write(to: root.appendingPathComponent("tasks.json"))
    mac.relaunch()
    let order = mac.store.manuallyOrderedTasks.map(\.id), before = mac.store.statuses
    mac.api.offline = true
    await mac.run()
    mac.relaunch()
    await mac.run()
    Check.expect(mac.store.statuses == before && mac.task(tasks[0].id)?.statusID == design.id, "offline, a column that only this Mac has stays")
    mac.api.offline = false
    let writes = mac.api.writes
    await mac.run()
    Check.expect(mac.store.statuses.map(\.name) == ["Backlog", "To do", "In progress", "Done"], "once the team's list loads, its columns, names and order are used")
    Check.expect(mac.task(tasks[0].id)?.statusID == "in_progress" && mac.store.manuallyOrderedTasks.map(\.id) == order, "tasks move to the built-in column and keep their order")
    await mac.run(); await mate.run()
    Check.expect(mac.api.writes == writes && mate.board == mac.board, "and nothing is sent")

    // Someone moved a task to their own column and quit before it was sent.
    workspace = mac.store.taskWorkspace; workspace.statuses.append(design)
    old = mac.store.tasks
    old[old.firstIndex { $0.id == tasks[3].id }!].place(in: design)
    try! encoder.encode(workspace).write(to: root.appendingPathComponent("task-workspace.json"))
    try! encoder.encode(old).write(to: root.appendingPathComponent("tasks.json"))
    mac.relaunch()
    await mac.run(); await mate.run()
    Check.equal(mate.task(tasks[3].id)?.statusID, "in_progress", "a move to such a column that was still unsent reaches the built-in one")

    let personal = Store(root: folder.appendingPathComponent("personal")); personal.load()
    let own = try! personal.addStatus(name: "Design", category: .inProgress)
    try! personal.updateStatus(id: "done", name: "Finished", position: 0)
    let kept = personal.statuses
    let again = Store(root: personal.root); again.load()
    Check.expect(personal.canEditStatuses && again.statuses == kept && kept.contains(own), "columns in the personal library are not touched")

    var archive = Exporter.archive(from: personal)
    archive.tasks = [TaskItem(label: "Imported", workflow: .inProgress, statusID: own.id)]
    mac.store.replaceAll(with: archive)
    await mac.run()
    let imported = mac.store.tasks.first { $0.label == "Imported" }
    Check.expect(!mac.store.statuses.contains(own) && imported?.statusID == "in_progress", "columns from an imported library give way to the team's as well")
}
#endif
