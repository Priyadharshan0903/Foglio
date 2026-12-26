#if FOGLIO_DEV
import Foundation
@testable import FoglioCore

@MainActor
func teamTrashTests() async {
    let team = WorkspaceTeam(id: UUID(), name: "Platform", ticketKey: "PLAT"), server = FakeTeamServer()
    await trashScenarios("in-memory server", team: team, first: server, second: server)
    await trashPageTests()
}

@MainActor
private func trashPageTests() async {
    Check.suite("The list of deleted team tasks") {}
    let suite = "FoglioTrashPage-\(UUID())"
    let defaults = UserDefaults(suiteName: suite)!
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
    let personal = Store(root: root); personal.load()
    let api = FixtureWorkspaceAPI(), state = AppState(defaults: defaults)
    let session = WorkspaceSession(state: state, personal: personal, defaults: defaults, api: api)
    await session.start()
    let none = await session.trash()
    Check.expect(none == nil, "Personal has no list")
    await session.perform(.list, selecting: api.first.id)
    let store = session.store, brief = TaskItem(label: "Brief"), slides = TaskItem(label: "Slides", meta: "For the review")
    store.addTask(brief); store.addTask(slides)
    await session.syncTasks()
    store.deleteTask(id: slides.id); store.deleteTask(id: brief.id)
    guard case .success(let trash) = await session.trash() else { return Check.expect(false, "the list loads") }
    Check.equal(Set(trash.items.map(\.id)), [brief.id, slides.id], "a task deleted a moment ago is in the list")
    let found = ["slid", "REVIEW", "PLAT-2", "nothing"].map { query in trash.items.filter { $0.matches(query, ticketKey: "PLAT") }.map(\.task.fields.title) }
    Check.expect(found[0] == ["Slides"] && found[1] == ["Slides"] && found[2].count == 1 && found[3].isEmpty, "it is filtered by title, description and number")

    let restored = await session.restoreTask(slides.id)
    Check.expect(restored == nil && store.tasks.map(\.id) == [slides.id], "a restored task is back on the board")
    let twice = await session.restoreTask(slides.id)
    Check.expect(twice != nil && store.tasks.count == 1, "restoring it again says why that fails")

    // Deleted by both people, and restored by one of them before this Mac could say so.
    api.offline = true
    store.deleteTask(id: slides.id); await session.syncTasks()
    let offline = await session.trash(), refused = await session.eraseTask(brief.id)
    if case .failure(let problem) = offline { Check.expect(problem.message.contains("reach the server") && refused == problem.message, "being offline is explained") } else { Check.expect(false, "being offline is explained") }
    api.offline = false
    try? await api.server(api.first.id).deleteTask(team: api.first.id, id: slides.id)
    let back = await session.restoreTask(slides.id)
    await session.syncTasks()
    Check.expect(back == nil && store.tasks.map(\.id) == [slides.id], "a delete that was still waiting does not undo the restore")

    let erased = await session.eraseTask(brief.id)
    let live = await session.eraseTask(slides.id)
    let left = await session.trash()
    if case .success(let list) = left { Check.expect(erased == nil && list.items.isEmpty, "a task deleted for good leaves the list") } else { Check.expect(false, "the list loads again") }
    Check.expect(live == "Move this task to the trash before deleting it." && store.tasks.map(\.id) == [slides.id], "a task on the board is never deleted for good")

    state.section = .tasks; state.showingDeletedTasks = true; state.search = "x"
    state.section = .tasks
    Check.expect(!state.showingDeletedTasks && state.search.isEmpty, "going to Tasks leaves the list and its filter")
    state.showingDeletedTasks = true
    await session.perform(.list, selecting: api.second.id)
    Check.expect(!state.showingDeletedTasks, "and so does another team")
}

/// Also called with two people on a disposable server.
@MainActor
func trashScenarios(_ name: String, team: WorkspaceTeam, first: TeamTaskAPI, second: TeamTaskAPI) async {
    Check.suite("Deleted team tasks — \(name)") {}
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FoglioTrash-\(UUID())")
    defer { try? FileManager.default.removeItem(at: folder) }
    let a = TestMac(folder.appendingPathComponent("a"), team, first), b = TestMac(folder.appendingPathComponent("b"), team, second)
    func settle() async { await a.run(); await b.run(); await a.run() }
    let story = TaskItem(label: "Trash story", type: .story), blocker = TaskItem(label: "Trash first"), last = TaskItem(label: "Trash last")
    var child = TaskItem(label: "Trash child", parentID: story.id, type: .task)
    child.blockedBy = [blocker.id]
    for task in [last, blocker, story] { a.store.addTask(task) }
    await a.run()
    a.store.addTask(child)
    await settle()
    let before = a.board, number = a.task(story.id)!.ticketID
    Check.expect(b.board == before && b.task(child.id)?.parentID == story.id, "both Macs start with the same board")

    // Undo, after the server has the delete.
    var writes = a.api.writes
    let copy = a.task(story.id)!
    a.store.deleteTask(id: story.id); await a.run()
    Check.equal(a.api.writes, writes + 1, "a delete does not also remove the links to the task")
    await b.run()
    Check.expect(b.task(story.id) == nil && b.task(child.id)?.parentID == nil, "it reaches the other Mac")
    a.store.addTask(copy)
    await settle()
    Check.expect(a.board == before && b.board == before && a.task(story.id)?.ticketID == number && a.task(child.id)?.parentID == story.id,
                 "undo brings back the same task with its number, links and place on the board")

    // The undone copy is older than the last change of a teammate.
    let old = a.task(blocker.id)!
    b.edit(blocker.id) { $0.label = "Trash first, renamed" }; await b.run()
    a.edit(blocker.id) { $0.priority = .high }
    a.store.deleteTask(id: blocker.id); await a.run()
    var edited = old; edited.priority = .high
    a.store.addTask(edited)
    await settle()
    Check.expect(a.task(blocker.id)?.label == "Trash first, renamed" && b.task(blocker.id)?.taskPriority == .high && a.board == b.board && b.task(child.id)?.blockedBy == [blocker.id],
                 "a teammate's last change and an edit that was never sent are both kept")

    let kept = a.task(last.id)!
    b.edit(last.id) { $0.label = "Trash last, renamed" }; await b.run()
    a.api.refusesWrites = true
    a.store.deleteTask(id: last.id); await a.run()
    a.store.addTask(kept)
    a.api.refusesWrites = false
    await settle()
    Check.expect(a.task(last.id)?.label == "Trash last, renamed" && a.board == b.board, "undo before the delete was sent does not bring back an older version")

    // A teammate restores a task that was deleted here.
    a.store.deleteTask(id: story.id); await settle()
    writes = a.api.writes
    _ = try? await second.restoreTask(team: team.id, id: story.id)
    await settle()
    Check.expect(a.task(story.id)?.ticketID == number && a.task(child.id)?.parentID == story.id && a.board == b.board && a.api.writes == writes, "a task that a teammate restores comes back here")

    a.store.deleteTask(id: story.id); await a.run()
    a.relaunch()
    a.store.addTask(copy)
    await settle()
    Check.expect(a.task(story.id)?.ticketID == number && b.task(story.id) != nil && a.board == b.board, "undo also works when the version it was deleted from is not known")
    // Deleted for good.
    _ = try? await second.eraseTask(team: team.id, id: story.id)
    await settle()
    Check.expect(a.task(story.id) != nil, "a task that is not in the trash cannot be deleted for good")
    a.store.deleteTask(id: story.id); await settle()
    let listed = try? await second.trash(team: team.id)
    Check.expect(listed?.items.first?.id == story.id && listed?.items.first?.trashedAt != nil && listed?.items.first?.task.fields.title == "Trash story", "the trash lists the last deleted task first")
    try? await second.eraseTask(team: team.id, id: story.id)
    a.store.addTask(copy)
    await settle(); await settle()
    let again = a.store.tasks.filter { $0.label == "Trash story" }
    Check.expect(again.count == 1 && again[0].id != story.id && a.board == b.board, "undo after that sends it as a new task")
    a.store.deleteTask(id: again[0].id)
    for id in [child.id, story.id, blocker.id, last.id] { a.store.deleteTask(id: id) }
    await settle()
}
#endif
