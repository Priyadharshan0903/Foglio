#if FOGLIO_DEV
import Foundation
@testable import FoglioCore

@MainActor
func teamCycleTests() async {
    let day = { (text: String) in try! JSONDecoder().decode(CalendarDay.self, from: Data("\"\(text)\"".utf8)) }
    Check.suite("Cycles") {
        func cycle(_ number: Int, _ from: String, _ to: String, _ name: String? = nil) -> TeamCycle {
            TeamCycle(id: UUID(), number: number, name: name, startsOn: day(from), endsOn: day(to))
        }
        let first = cycle(1, "2026-03-02", "2026-03-15"), second = cycle(2, "2026-03-16", "2026-03-22", "Launch")
        Check.expect(first.label == "Cycle 1" && second.label == "Cycle 2: Launch", "a cycle shows its number and name")
        Check.expect(first.phase(today: day("2026-03-01")) == .upcoming && first.phase(today: day("2026-03-02")) == .running
                     && first.phase(today: day("2026-03-15")) == .running && first.phase(today: day("2026-03-16")) == .past, "it runs from its first day to the end of its last")
        for zone in ["Pacific/Kiritimati", "America/Los_Angeles"] {
            var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: zone)!
            let today = day("2026-03-10").date(calendar: calendar)!, later = day("2026-06-01").date(calendar: calendar)!
            Check.expect(TeamCycle.next(after: [], today: today, calendar: calendar) == (day("2026-03-10"), day("2026-03-23")), "the first suggestion is two weeks from today")
            Check.expect(TeamCycle.next(after: [first, second], today: today, calendar: calendar) == (day("2026-03-23"), day("2026-03-29")), "the next follows the last one and is as long")
            Check.expect(TeamCycle.next(after: [first], today: later, calendar: calendar) == (day("2026-06-01"), day("2026-06-14")), "but does not start in the past")
        }
        var filter = TaskFilter(); filter.cycles = [first.id, second.id]
        var task = TaskItem(label: "Planned"); task.cycleID = first.id
        Check.expect(filter.matches(task) && !filter.matches(TaskItem(label: "Loose")), "the filter keeps the tasks of a cycle")
        filter.prune(to: [], cycles: [first])
        Check.expect(filter.cycles == [first.id], "and drops a deleted cycle")
        let values = try! JSONDecoder().decode([TaskHistory.Value].self, from: Data(#"[{"id":"x","number":3,"name":"Launch"},{"id":"x","number":4}]"#.utf8))
        Check.equal(values, [.text("Cycle 3: Launch"), .text("Cycle 4")], "the history names a cycle")
        let old = try! JSONDecoder().decode(TeamPlan.self, from: Data(#"{"labels":[],"projects":[]}"#.utf8))
        Check.expect(old.cycles.isEmpty, "a file from before cycles still opens")
    }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("FoglioCycles-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    let api = FixtureWorkspaceAPI(), server = try! api.server(api.first.id)
    await cycleScenarios("test server", team: api.first, owner: server, member: server)

    // A teammate deletes the cycle that this Mac has just chosen.
    let line = UnreliableTeamAPI(server), mac = TestMac(root, api.first, line)
    let task = TaskItem(label: "Refused cycle")
    let cycle: TeamCycle = try! await server.add(team: api.first.id, id: UUID(), fields: ["startsOn": "2027-01-04", "endsOn": "2027-01-10"])
    mac.store.addTask(task); await mac.run()
    mac.edit(task.id) { $0.cycleID = cycle.id; $0.label = "Kept title" }
    line.beforeWrite = { line.beforeWrite = nil; try? await server.delete(TeamCycle.self, team: api.first.id, id: cycle.id) }
    await mac.run(); await mac.run()
    Check.expect(mac.task(task.id)?.cycleID == nil && mac.task(task.id)?.label == "Kept title", "a refused cycle is undone and the rest of the edit is kept")
}

/// Also called with an owner and a member on a disposable server.
@MainActor
func cycleScenarios(_ name: String, team: WorkspaceTeam, owner: TeamTaskAPI & TeamPlanAPI, member: TeamTaskAPI & TeamPlanAPI) async {
    Check.suite("Cycles — \(name)") {}
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FoglioCycle-\(UUID())")
    defer { try? FileManager.default.removeItem(at: folder) }
    let a = TestMac(folder.appendingPathComponent("a"), team, owner), b = TestMac(folder.appendingPathComponent("b"), team, member)
    let task = TaskItem(label: "Cycle check")
    do {
        let first: TeamCycle = try await member.add(team: team.id, id: UUID(), fields: ["startsOn": "2026-03-02", "endsOn": "2026-03-15"])
        let second: TeamCycle = try await member.add(team: team.id, id: UUID(), fields: ["name": "Launch", "startsOn": "2026-03-16", "endsOn": "2026-03-29"])
        Check.expect(second.number == first.number + 1 && first.name == nil && second.endsOn.text == "2026-03-29", "a member can add cycles, which are numbered")
        do {
            let _: TeamCycle = try await member.add(team: team.id, id: UUID(), fields: ["startsOn": "2026-03-29", "endsOn": "2026-04-05"])
            Check.expect(false, "cycles cannot overlap")
        } catch let error as WorkspaceError { Check.expect(error.status == 409, "cycles cannot overlap, not even by a day") }
        a.store.addTask(task)
        await a.run()
        a.edit(task.id) { $0.cycleID = second.id }
        await a.run(); await b.run()
        Check.expect(b.store.plan.cycles == [first, second] && b.task(task.id)?.cycleID == second.id, "a task's cycle reaches the other Mac")
        b.edit(task.id) { $0.cycleID = nil }; a.edit(task.id) { $0.label = "Cycle check 2" }
        await b.run(); await a.run(); await b.run()
        Check.expect(a.task(task.id)?.cycleID == nil && b.task(task.id)?.label == "Cycle check 2", "it can be cleared while someone edits another field")
        let edited: TeamCycle = try await member.edit(team: team.id, id: first.id, fields: ["name": "Start", "endsOn": "2026-03-10"])
        a.edit(task.id) { $0.cycleID = first.id }
        await a.run(); await b.run()
        Check.expect(edited.label == "Cycle \(first.number): Start" && b.store.plan.cycles.first == edited && b.task(task.id)?.cycleID == first.id, "a new name and day reach everyone")
        try await owner.delete(TeamCycle.self, team: team.id, id: first.id)
        await a.run(); await b.run()
        Check.expect(b.store.plan.cycles == [second] && b.task(task.id) != nil && b.task(task.id)?.cycleID == nil && a.task(task.id)?.cycleID == nil, "a deleted cycle leaves its tasks")
        b.relaunch()
        Check.equal(b.store.plan.cycles, [second], "cycles are there before the server answers")
        try await owner.delete(TeamCycle.self, team: team.id, id: second.id)
        a.store.deleteTask(id: task.id); await a.run()
    } catch { Check.expect(false, "cycles failed — \(error.localizedDescription)") }
}
#endif
