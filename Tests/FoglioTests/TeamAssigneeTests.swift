#if FOGLIO_DEV
import Foundation
@testable import FoglioCore

@MainActor
func teamAssigneeTests() async {
    Check.suite("Team assignees") {}
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FoglioAssignees-\(UUID())")
    defer { try? FileManager.default.removeItem(at: folder) }
    let team = WorkspaceTeam(id: UUID(), name: "Platform", ticketKey: "PLAT")
    func member(_ name: String?, _ email: String? = nil) -> OrganizationMember {
        OrganizationMember(userId: UUID(), role: "member", joinedAt: Date(), isCurrentUser: false, name: name, email: email)
    }
    let maya = member("Maya Chen", "maya@north.example"), ben = member("Ben Ortiz", "ben@north.example"), twin = member("Ben Ortiz", "ben.o@north.example"), unnamed = member(nil)
    let server = FakeTeamServer()
    server.people = [ben, twin, unnamed, maya]
    func mac(_ name: String, _ server: FakeTeamServer = server) -> TestMac {
        let mac = TestMac(folder.appendingPathComponent(name), team, server)
        mac.api.me = maya.id
        return mac
    }
    func assign(_ mac: TestMac, _ id: UUID, _ person: OrganizationMember?) {
        mac.edit(id) { mac.store.assign(person.map { .person($0.id) } ?? .nobody, to: &$0) }
    }
    func name(_ mac: TestMac, _ id: UUID) -> String? { mac.task(id)?.assignee }

    let a = mac("a"), b = mac("b")
    let search = TaskItem(label: "Search"), typed = TaskItem(label: "Typed", assignee: "Benny"), other = TaskItem(label: "Other")
    for task in [search, typed, other] { a.store.addTask(task) }
    await a.run(); await b.run()
    Check.equal(server.memberReads, 2, "each Mac reads the people once")
    assign(a, search.id, ben)
    await a.run()
    b.api.offline = true
    b.edit(search.id) { $0.label = "Search v2" }
    await b.run()
    Check.expect(name(b, search.id) == nil && b.task(search.id)?.label == "Search v2", "offline, a teammate's choice is not here yet")
    b.api.offline = false
    await b.run(); await a.run()
    Check.expect(name(a, search.id) == "Ben Ortiz" && name(b, search.id) == "Ben Ortiz" && b.task(search.id)?.assigneeID == ben.id && a.task(search.id)?.label == "Search v2",
                 "a person and a title that two people changed are both kept")
    b.api.offline = true
    assign(b, search.id, maya); await b.run(); b.relaunch()
    Check.expect(name(b, search.id) == "Maya Chen" && b.store.assignablePeople.count == 4, "names and the people to choose from work offline, also after a relaunch")
    b.api.offline = false
    await b.run(); await a.run()
    Check.equal(a.task(search.id)?.assigneeID, maya.id, "a change made offline is sent")
    a.api.offline = true
    assign(a, search.id, nil); await a.run()
    a.api.offline = false
    await a.run(); await b.run()
    Check.expect(b.task(search.id)?.assignedTo == .nobody && name(b, search.id) == nil, "clearing reaches the other Mac")

    let writes = a.api.writes
    a.edit(typed.id) { $0.label = "Typed v2" }
    await a.run(); await b.run()
    Check.expect(name(a, typed.id) == "Benny" && name(b, typed.id) == nil && a.api.writes == writes + 1, "an old typed name stays on its own Mac")
    b.edit(typed.id) { $0.priority = .high }
    await b.run(); await a.run()
    Check.equal(name(a, typed.id), "Benny", "also when a teammate changes something else")
    assign(b, typed.id, twin)
    await b.run(); await a.run()
    Check.expect(a.task(typed.id)?.assignedTo == .person(twin.id) && name(a, typed.id) == "Ben Ortiz", "until someone picks a person")

    assign(a, search.id, ben); assign(a, other.id, unnamed)
    await a.run()
    let tasks = a.store.tasks
    Check.equal(TaskFilter.people(in: tasks).count, 3, "two people with one name are two choices in the filter")
    var filter = TaskFilter(); filter.people = [.person(twin.id)]
    Check.equal(tasks.filter(filter.matches).map(\.id), [typed.id], "and are filtered apart")
    let rows = TaskGrouping.assignee.groups(of: tasks, among: tasks)
    Check.expect(rows.count == 3 && Set(rows.map(\.value)) == [.person(.person(ben.id)), .person(.person(twin.id)), .person(.person(unnamed.id))], "and are two rows on the board")
    Check.expect(a.store.label(of: .person(ben.id)) == "Ben Ortiz · ben@north.example" && a.store.label(of: .person(maya.id)) == "Maya Chen", "an email tells them apart, and is left out for everyone else")
    let code = unnamed.id.uuidString.prefix(4)
    Check.equal(name(a, other.id), "Person \(code)", "someone without a name has a short code")
    Check.expect(a.task(search.id)!.matches("ortiz") && Exporter.tasksMarkdown(tasks, statuses: a.store.statuses).contains("Assignee: Ben Ortiz"), "search and export use the name")
    try! a.store.moveCard(other.id, to: "todo", group: .person(.person(twin.id)), relativeTo: nil, after: false)
    await a.run(); await b.run()
    Check.expect(b.task(other.id)?.assigneeID == twin.id && name(b, other.id) == "Ben Ortiz", "dropping a card in a person's row assigns that person")

    server.people = [OrganizationMember(userId: ben.id, role: "member", joinedAt: Date(), isCurrentUser: false, name: "Benito Ortiz", email: ben.email), unnamed, maya]
    a.relaunch(); await a.run()
    Check.equal(name(a, search.id), "Benito Ortiz", "a new name shows on the tasks a person already has")
    Check.expect(name(a, typed.id) == "Ben Ortiz (left the team)" && !a.store.assignablePeople.contains { $0.id == twin.id }, "someone who left is marked, and cannot be chosen again")
    let c = mac("c"); await c.run()
    Check.expect(name(c, typed.id) == "Former member" && c.task(typed.id)?.assigneeID == twin.id, "a Mac that never knew them says so as well")
    c.edit(typed.id) { $0.label = "Typed v3" }
    let kept = await c.run()?.problem
    await a.run()
    Check.expect(kept == nil && a.task(typed.id)?.assigneeID == twin.id && a.task(typed.id)?.label == "Typed v3", "their tasks can be edited and stay theirs")
    let before = a.store.tasks
    let drops: [Assignee] = [.person(twin.id), .name("Benny")]
    Check.expect(drops.allSatisfy { person in a.store.failure { try a.store.moveCard(search.id, to: "done", group: .person(person), relativeTo: nil, after: false) } != nil } && a.store.tasks == before,
                 "a card cannot be dropped in the row of someone who left, or of a typed name")
    try! a.store.moveCard(typed.id, to: "done", group: .person(.person(twin.id)), relativeTo: nil, after: false)
    Check.expect(a.task(typed.id)?.done == true, "but can move inside its own row")

    server.people.removeAll { $0.id == unnamed.id }
    let earlier = b.task(search.id)?.assigneeID
    assign(b, search.id, unnamed)
    let undone = await b.run()?.undone
    Check.equal(undone, "Your change to \(b.task(search.id)!.ticketID) was undone. Choose an assignee from this team.", "the app says when the server refuses a person")
    await b.run()
    Check.expect(b.task(search.id)?.assigneeID == earlier && !b.store.assignablePeople.contains { $0.id == unnamed.id }, "and then learns who is still on the team")
    assign(b, search.id, maya)
    let fixed = await b.run()?.problem
    await a.run()
    Check.expect(fixed == nil && name(a, search.id) == "Maya Chen", "choosing someone else sends the task")

    let dana = member("Dana Kaur")
    server.people.append(dana)
    let late = mac("late"); await late.run()
    assign(late, search.id, dana)
    await late.run(); await b.run()
    Check.equal(name(b, search.id), "Dana Kaur", "someone who joined a moment ago is looked up")

    // A version from before people could be assigned skipped them and moved on.
    b.sync.stop()
    let file = b.root.appendingPathComponent("team-sync.json")
    var old = try! JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
    old["people"] = nil
    var confirmed = old["confirmed"] as! [Any]
    for i in confirmed.indices {
        guard var entry = confirmed[i] as? [String: Any], var fields = entry["fields"] as? [String: Any] else { continue }
        fields["assigneeId"] = nil; entry["fields"] = fields; confirmed[i] = entry
    }
    old["confirmed"] = confirmed
    try! JSONSerialization.data(withJSONObject: old).write(to: file)
    for id in [search.id, typed.id] { b.edit(id) { ($0.assigneeID, $0.assignee) = (nil, id == typed.id ? "Benny" : nil) } }
    b.edit(search.id) { $0.label = "Search v5" }
    b.relaunch()
    await b.run(); await a.run()
    Check.expect(name(b, search.id) == "Dana Kaur" && a.task(search.id)?.label == "Search v5" && a.task(search.id)?.assigneeID == dana.id && b.task(typed.id)?.assigneeID == twin.id,
                 "updating the app finds people who were assigned earlier, and keeps unsent edits")

    let personal = Store(root: folder.appendingPathComponent("personal")); personal.load()
    personal.addTask(TaskItem(label: "Own", assignee: "Benny"))
    let saved = String(decoding: try! Data(contentsOf: personal.root.appendingPathComponent("tasks.json")), as: UTF8.self)
    Check.expect(!personal.choosesPeople && !saved.contains("assigneeID") && personal.people.isEmpty, "Personal still has typed names, and its file does not change")
    personal.replaceAll(with: Exporter.archive(from: a.store))
    let copied = personal.tasks.first { $0.id == typed.id }
    Check.expect(copied?.assigneeID == nil && copied?.assignee == "Ben Ortiz (left the team)", "a team library that is imported there brings only the names")
}
#endif
