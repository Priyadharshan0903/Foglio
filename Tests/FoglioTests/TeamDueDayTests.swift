#if FOGLIO_DEV
import Foundation
@testable import FoglioCore

@MainActor
func teamDueDayTests() async {
    Check.suite("Due days of team tasks") {}
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FoglioDueDays-\(UUID())")
    defer { try? FileManager.default.removeItem(at: folder); travel(to: nil) }
    let team = WorkspaceTeam(id: UUID(), name: "Platform", ticketKey: "PLAT"), server = FakeTeamServer()
    let a = TestMac(folder.appendingPathComponent("a"), team, server), b = TestMac(folder.appendingPathComponent("b"), team, server)
    func due(_ mac: TestMac, _ id: UUID) -> String? { mac.task(id)?.dueDate.map { CalendarDay($0).text } }

    travel(to: "Asia/Tokyo")
    let morning = day("2026-03-05")!, evening = morning.addingTimeInterval(18.5 * 3600)
    Check.expect(CalendarDay(morning).text == "2026-03-05" && CalendarDay(evening).text == "2026-03-05" && day("soon") == nil, "a day covers every time on it")
    let task = TaskItem(label: "Brief", dueDate: evening), other = TaskItem(label: "Slides", dueDate: morning)
    a.store.addTask(task); a.store.addTask(other)
    await a.run()
    Check.expect(server.field("dueOn", of: task.id) == "2026-03-05" && !server.gotMoment, "only the day is sent")

    travel(to: "America/Los_Angeles")
    await b.run()
    Check.equal(due(b, task.id), "2026-03-05", "it is the same day in another time zone")
    a.relaunch()
    let writes = a.api.writes
    await a.run()
    Check.expect(due(a, other.id) == "2026-03-05" && due(a, task.id) == "2026-03-05" && a.api.writes == writes, "travelling moves no due date and sends nothing")
    a.edit(other.id) { $0.dueDate = day("2026-03-09") }
    b.edit(other.id) { $0.label = "Slides v2" }
    await a.run(); await b.run()
    Check.expect(due(b, other.id) == "2026-03-09" && b.task(other.id)?.label == "Slides v2", "a new day chosen after that is sent")

    b.edit(task.id) { $0.dueDate = day("2026-03-05")!.addingTimeInterval(9 * 3600) }
    let timed = b.task(task.id)?.dueDate, sent = b.api.writes
    a.edit(task.id) { $0.label = "Brief v2" }
    await b.run(); await a.run(); await b.run()
    Check.expect(b.task(task.id)?.dueDate == timed && b.task(task.id)?.label == "Brief v2" && b.api.writes == sent, "a time of day stays on this Mac, also when a teammate edits the task")
    a.edit(task.id) { $0.dueDate = nil }
    await a.run(); await b.run()
    Check.expect(b.task(task.id)?.dueDate == nil && server.field("dueOn", of: task.id) == nil, "a due date can be removed")

    await update(from: folder.appendingPathComponent("old"), team)
}

/// The first sync after an update reads files that hold a moment and no day.
@MainActor
private func update(from root: URL, _ team: WorkspaceTeam) async {
    travel(to: "America/Los_Angeles")
    let server = FakeTeamServer()
    let mac = TestMac(root, team, server)
    let late = day("2026-04-01")!.addingTimeInterval(20 * 3600)
    let kept = TaskItem(label: "Kept", dueDate: late), edited = TaskItem(label: "Edited", dueDate: late), plain = TaskItem(label: "Plain")
    for task in [kept, edited, plain] { mac.store.addTask(task) }
    await mac.run()
    let file = root.appendingPathComponent("team-sync.json")
    var json = try! JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
    json["dueDates"] = nil; json["format"] = nil
    // A dictionary with UUID keys is saved as a list of keys and values.
    json["confirmed"] = (json["confirmed"] as! [Any]).map { item -> Any in
        guard var confirmed = item as? [String: Any], var fields = confirmed["fields"] as? [String: Any] else { return item }
        if fields.removeValue(forKey: "dueOn") != nil { fields["dueAt"] = late.timeIntervalSinceReferenceDate }
        confirmed["fields"] = fields
        return confirmed
    }
    try! JSONSerialization.data(withJSONObject: json).write(to: file)
    mac.relaunch()
    mac.edit(edited.id) { $0.dueDate = day("2026-04-03") }
    let writes = mac.api.writes
    await mac.run()
    Check.expect(mac.task(kept.id)?.dueDate == late && mac.task(plain.id)?.dueDate == nil, "updating keeps every due date with its time")
    Check.expect(mac.api.writes == writes + 1 && server.field("dueOn", of: edited.id) == "2026-04-03" && !server.gotMoment, "and sends only the edit that was waiting")
}

private func day(_ text: String) -> Date? { CalendarDay(text: text).date() }

/// Changes the time zone of this process, or puts back the one of the Mac.
private func travel(to zone: String?) {
    if let zone { setenv("TZ", zone, 1) } else { unsetenv("TZ") }
    tzset()
    NSTimeZone.resetSystemTimeZone()
}
#endif
