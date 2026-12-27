#if FOGLIO_DEV
import Foundation
@testable import FoglioCore

@MainActor
func teamTaskDetailsTests() async {
    Check.suite("Who created a team task, and when it started") {}
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FoglioDetails-\(UUID())")
    defer { try? FileManager.default.removeItem(at: folder) }
    let team = WorkspaceTeam(id: UUID(), name: "Platform", ticketKey: "PLAT"), server = FakeTeamServer(), maya = UUID()
    server.creator = maya
    server.columns.append(["id": "no", "name": "Canceled", "category": "canceled"])
    let a = TestMac(folder.appendingPathComponent("a"), team, server), b = TestMac(folder.appendingPathComponent("b"), team, server)
    let task = TaskItem(label: "Search")
    func details() -> TeamTaskDetails? { b.store.taskDetails[task.id] }
    a.store.addTask(task)
    await a.run(); await b.run()
    Check.equal(details(), TeamTaskDetails(createdBy: maya), "the creator is known on every Mac, and work has not started")
    b.store.editingTaskIds = [task.id]
    a.store.setStatus(taskId: task.id, statusID: "in_progress"); await a.run()
    a.store.setStatus(taskId: task.id, statusID: "no"); await a.run()
    await b.run()
    Check.expect(details()?.startedAt != nil && details()?.canceledAt != nil && b.task(task.id)?.done == false, "an open task shows when it started and was canceled, without changing what is being edited")
    b.store.editingTaskIds = []
    await b.run()
    let known = details()
    b.api.offline = true; b.relaunch()
    Check.expect(known != nil && details() == known, "and it is known offline")
    a.store.setStatus(taskId: task.id, statusID: "todo"); await a.run()
    b.api.offline = false; await b.run()
    Check.expect(details()?.canceledAt == nil && details()?.startedAt == known?.startedAt, "a task that is open again is no longer canceled")

    let file = b.root.appendingPathComponent("team-sync.json")
    var json = try! JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
    json["details"] = nil; json["format"] = nil
    try! JSONSerialization.data(withJSONObject: json).write(to: file)
    b.relaunch(); await b.run()
    Check.equal(details()?.createdBy, maya, "updating from the previous version finds it")
    a.store.deleteTask(id: task.id); await a.run(); await b.run()
    Check.expect(b.store.taskDetails.isEmpty, "a deleted task leaves nothing behind")
}
#endif
