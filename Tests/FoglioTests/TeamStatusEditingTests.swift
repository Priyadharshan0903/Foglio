#if FOGLIO_DEV
import Foundation
@testable import FoglioCore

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
