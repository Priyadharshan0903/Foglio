#if FOGLIO_DEV
import Foundation
@testable import FoglioCore

@MainActor
func teamTrashTests() async {
    let team = WorkspaceTeam(id: UUID(), name: "Platform", ticketKey: "PLAT"), server = FakeTeamServer()
    await trashScenarios("in-memory server", team: team, first: server, second: server)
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
    for id in [child.id, story.id, blocker.id, last.id] { a.store.deleteTask(id: id) }
    await settle()
}
#endif
