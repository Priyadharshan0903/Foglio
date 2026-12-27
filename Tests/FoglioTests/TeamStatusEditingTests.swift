#if FOGLIO_DEV
import Foundation
@testable import FoglioCore

@MainActor
func teamStatusEditingTests() async {
    Check.suite("Editing team statuses") {}
    let suite = "FoglioStatusEditing-\(UUID())"
    let defaults = UserDefaults(suiteName: suite)!
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
    let personal = Store(root: root); personal.load()
    let api = FixtureWorkspaceAPI()
    let session = WorkspaceSession(state: AppState(defaults: defaults), personal: personal, defaults: defaults, api: api)
    await session.start()
    Check.expect(session.statusEditing == nil && StatusEditing.personal(personal).categories == [.backlog, .todo, .inProgress, .done],
                 "Personal has no canceled category and needs no server")
    await session.perform(.list, selecting: api.third.id)
    Check.expect(session.activeOrganization?.canManage == false && session.statusEditing == nil, "a member gets no controls")
    api.organizations[1] = Organization(id: api.organizations[1].id, name: "Field Journal", role: "admin", teams: [api.third])
    await session.perform(.list, selecting: api.third.id)
    Check.expect(session.statusEditing?.categories == TaskWorkflow.allCases, "an admin gets them, with Canceled as a category")

    await session.perform(.list, selecting: api.first.id)
    guard let editing = session.statusEditing else { Check.expect(false, "an owner can edit the statuses"); return }
    let server = try! api.server(api.first.id), store = session.store
    let mate = TestMac(root.appendingPathComponent("mate"), api.first, server)
    func names() -> [String] { store.statuses.map(\.name) }
    func id(_ name: String) -> String { store.statuses.first { $0.name == name }?.id ?? "none" }
    func status(_ name: String) -> TaskBoardStatus { store.statuses.first { $0.name == name }! }
    func column(_ task: UUID, in store: Store) -> String { store.tasks.first { $0.id == task }.map { store.status(for: $0).name } ?? "gone" }

    var problems = [await editing.add("Review", .inProgress, Mark.pink.code), await editing.add("Dropped", .canceled, nil)]
    Check.expect(problems == [nil, nil] && names() == ["Backlog", "To do", "In progress", "Review", "Done", "Dropped"] && status("Review").color == Mark.pink.code
                 && status("Dropped").category == .canceled, "a new column shows where the server put it, with its color and category")
    problems = [await editing.edit(status("To do"), "Next", nil), await editing.edit(status("Review"), "Review", nil), await editing.move(id("Dropped"), 0)]
    await mate.run()
    Check.expect(problems == [nil, nil, nil] && names() == ["Dropped", "Backlog", "Next", "In progress", "Review", "Done"] && status("Review").color == nil && mate.store.statuses == store.statuses,
                 "a new name, color and position reach every Mac, also for a built-in column")

    let before = store.statuses
    var problem = await editing.add("review", .todo, nil)
    Check.expect(problem == "A status with this name already exists." && store.statuses == before, "a refused change says why and changes nothing")
    api.offline = true
    problem = await editing.edit(status("Review"), "Checking", nil)
    let refusal = await editing.delete(status("Review"), nil)
    Check.expect(problem == "Can’t reach the server. Try again when you’re online." && refusal?.message == problem && refusal?.needsDestination == false && store.statuses == before,
                 "offline, a change is explained and not made")
    api.offline = false
    await session.syncTasks(); await mate.run()
    Check.expect(store.statuses == before && mate.store.statuses == before, "and it is not sent later")

    // The server moves the tasks it has in the column, so it must have them first.
    let task = TaskItem(label: "Search"), other = TaskItem(label: "Index")
    store.addTask(task); store.addTask(other)
    await session.syncTasks()
    store.setStatus(taskId: task.id, statusID: id("Review"))
    let deleted = await editing.delete(status("Review"), id("Next"))
    await mate.run()
    Check.expect(deleted == nil && !names().contains("Review") && column(task.id, in: store) == "Next" && column(task.id, in: mate.store) == "Next",
                 "a move that was still waiting is sent before the column is deleted")

    _ = await editing.add("Testing", .inProgress, nil); await mate.run()
    store.setStatus(taskId: other.id, statusID: id("Testing"))
    store.editingTaskIds = [task.id]
    let waiting = await editing.delete(status("Testing"), "done")
    Check.expect(waiting?.message.contains("Close the open task") == true && names().contains("Testing"), "while an open task holds the changes back, the column stays")
    store.editingTaskIds = []
    await session.syncTasks(); await mate.run()

    mate.store.setStatus(taskId: task.id, statusID: id("Testing")); await mate.run()
    mate.store.setStatus(taskId: other.id, statusID: "todo"); await mate.run()
    let unseen = await editing.delete(status("Testing"), nil)
    Check.expect(unseen?.needsDestination == true && names().contains("Testing"), "a task that a teammate moved there needs a destination")
    let moved = await editing.delete(status("Testing"), "done")
    await mate.run()
    Check.expect(moved == nil && column(task.id, in: store) == "Done" && column(task.id, in: mate.store) == "Done", "which the server then uses")

    api.refusal = WorkspaceError(status: 403, message: "Only owners and admins can do this.")
    api.organizations[0] = Organization(id: api.organizations[0].id, name: "North Studio", role: "member", teams: [api.first, api.second])
    problem = await editing.add("Late", .todo, nil)
    Check.expect(problem == "Only owners and admins can do this." && session.statusEditing == nil && !names().contains("Late"), "someone who lost the role sees why, and the controls go away")

    Check.suite("Deleting a status") {
        let todo = TaskBoardStatus.starters[1], done = TaskBoardStatus(id: "done", name: "Done", category: .done)
        let dropped = TaskBoardStatus(id: "a", name: "Dropped", category: .canceled), never = TaskBoardStatus(id: "b", name: "Never", category: .canceled)
        Check.equal([TaskStatusDeletion.suggestion(for: dropped, in: [todo, never, dropped]), TaskStatusDeletion.suggestion(for: dropped, in: [todo, dropped])], ["b", "done"],
                    "canceled tasks stay canceled if they can")
        let effects = [(todo, done), (todo, dropped), (done, todo), (dropped, done), (dropped, never)].map { TaskStatusDeletion.effect(of: $1, from: $0, one: true) }
        Check.equal(effects, ["This completes the task.", "This cancels the task.", "This reopens the task.", "This completes the task.", nil], "the effect on the tasks is named")
    }
}

/// Also called with an owner and a member on a disposable server.
@MainActor
func statusScenarios(_ name: String, team: WorkspaceTeam, owner: TeamTaskAPI & TeamStatusAPI, member: TeamTaskAPI & TeamStatusAPI) async {
    Check.suite("Team statuses — \(name)") {}
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FoglioStatuses-\(UUID())")
    defer { try? FileManager.default.removeItem(at: folder) }
    let mac = TestMac(folder, team, member), task = TaskItem(label: "Status check")
    let id = UUID().uuidString.lowercased()
    do {
        let added = try await owner.addStatus(team: team.id, fields: ["id": id, "name": "Dropped", "category": "canceled", "color": Mark.teal.code])
        Check.expect(added.last == TaskBoardStatus(id: id, name: "Dropped", category: .canceled, color: Mark.teal.code), "the owner adds a canceled column with a color")
        let edited = try await owner.editStatus(team: team.id, id: id, fields: ["name": "Won’t do", "color": NSNull(), "position": 0])
        Check.expect(edited.first == TaskBoardStatus(id: id, name: "Won’t do", category: .canceled), "and changes its name, color and position")
        mac.store.addTask(task); await mac.run()
        mac.store.setStatus(taskId: task.id, statusID: id); await mac.run()
        do {
            try await owner.deleteStatus(team: team.id, id: id, movingTasksTo: nil)
            Check.expect(false, "a column with a task needs a destination")
        } catch let error as WorkspaceError { Check.expect(error.status == 409, "a column with a task needs a destination") }
        try await owner.deleteStatus(team: team.id, id: id, movingTasksTo: "todo")
        await mac.run()
        Check.expect(mac.task(task.id)?.statusID == "todo" && !mac.store.statuses.contains { $0.id == id }, "its task goes there on the other Mac")
        mac.store.deleteTask(id: task.id); await mac.run()
    } catch { Check.expect(false, "editing statuses failed — \(error.localizedDescription)") }
}
#endif
