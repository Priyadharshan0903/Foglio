#if FOGLIO_DEV
import AppKit
@testable import FoglioCore

@MainActor
func teamPlanTests() async {
    Check.suite("Team labels and projects") {}
    let suite = "FoglioTeamPlan-\(UUID())"
    let defaults = UserDefaults(suiteName: suite)!
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
    let personal = Store(root: root); personal.load()
    let api = FixtureWorkspaceAPI(), state = AppState(defaults: defaults)
    let server = try! api.server(api.first.id)
    server.seed("label", ["name": "Older", "color": "#7fa6de"])
    server.seed("project", ["name": "Website"])
    let session = WorkspaceSession(state: state, personal: personal, defaults: defaults, api: api)
    await session.start()
    Check.expect(personal.plan == TeamPlan(), "Personal has no team lists")
    await session.perform(.list, selecting: api.first.id)
    await session.syncTasks()
    let store = session.store, mate = TestMac(root.appendingPathComponent("mate"), api.first, server)
    Check.expect(store.plan.labels.map(\.name) == ["Older"] && store.plan.projects.map(\.name) == ["Website"], "labels and projects that the change feed left out are found")
    let reads = server.planReads
    await session.syncTasks(); await session.syncTasks()
    Check.equal(server.planReads, reads, "and the lists are read only once")

    let task = TaskItem(label: "Search", project: "website", labels: ["older", "Design"])
    store.addTask(task)
    await session.syncTasks(); await mate.run()
    Check.expect(mate.task(task.id)?.labels == ["Older", "Design"] && store.tasks[0].labels == ["Older", "Design"] && store.tasks[0].project == "Website"
                 && store.plan.labels.map(\.name) == ["Design", "Older"] && mate.store.plan == store.plan, "a typed name takes the team's spelling, and a new one joins the list")

    let design = store.plan.label(named: "design")!
    var problem = await session.save(TeamLabel.self, id: design.id, fields: ["name": "UX", "color": Mark.teal.code])
    await mate.run()
    Check.expect(problem == nil && store.plan.label(named: "ux")?.color == Mark.teal.code && mate.store.plan == store.plan
                 && store.tasks[0].labels == ["Older", "UX"] && mate.task(task.id)?.labels == ["Older", "UX"], "a label's new name and color reach every task and Mac")
    problem = await session.save(TeamLabel.self, id: nil, fields: ["name": "OLDER"])
    Check.expect(problem == "A label with this name already exists." && store.plan.labels.count == 2, "a refused label says why")
    api.offline = true
    problem = await session.delete(design)
    Check.expect(problem?.contains("online") == true && store.plan.labels.count == 2, "offline, nothing changes here")
    api.offline = false

    // The new name arrives while this Mac has added another label.
    mate.edit(task.id) { $0.labels = ["Older", "UX", "Later"] }
    _ = await session.save(TeamLabel.self, id: design.id, fields: ["name": "Research"])
    var changed = store.tasks[0]; changed.labels?.append("Soon"); store.update(changed)
    await session.syncTasks(); await mate.run(); await session.syncTasks()
    Check.equal(store.tasks[0].labels, ["Older", "Research", "Soon", "Later"], "labels that two people add at once are both kept, and the old name does not return")
    Check.expect(mate.task(task.id)?.labels == store.tasks[0].labels && !store.plan.labels.contains { $0.name == "UX" }, "on both Macs")
    problem = await session.delete(store.plan.label(named: "Research")!)
    await mate.run()
    Check.expect(problem == nil && store.tasks[0].labels == ["Older", "Soon", "Later"] && mate.store.plan == store.plan, "a deleted label leaves its tasks")

    let logo = root.appendingPathComponent("logo.png")
    let image = NSImage(size: NSSize(width: 8, height: 8), flipped: false) { NSColor.red.setFill(); $0.fill(); return true }
    try! NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: logo)
    try! store.setProjectLogo("Website", from: logo)
    try! mate.store.setProjectLogo("Website", from: logo)
    state.taskProject = "Website"
    let site = store.plan.project(named: "Website")!, lead = UUID()
    problem = await session.save(TeamProject.self, id: site.id, fields: ["name": "Site", "status": "started", "leadId": lead.uuidString, "startOn": "2026-03-01", "targetOn": "2026-04-30"])
    await mate.run()
    let saved = mate.store.plan.project(named: "Site")
    Check.expect(problem == nil && saved?.status == .started && saved?.leadId == lead && saved?.targetOn?.text == "2026-04-30" && mate.task(task.id)?.project == "Site", "a project's details and name reach every Mac")
    Check.expect(state.taskProject == "Site" && store.projectLogoURL("Site") != nil && mate.store.projectLogoURL("Site") != nil && store.projectLogoURL("Website") == nil,
                 "the open page and each Mac's logo follow the name")
    problem = await session.share(saved!, with: api.second.id, true)
    Check.expect(problem == nil && store.plan.project(named: "Site")?.teamIds.contains(api.second.id) == true, "a project can be shared with another team")
    problem = await session.share(store.plan.project(named: "Site")!, with: api.second.id, false)
    Check.expect(problem == nil && store.plan.project(named: "Site")?.teamIds.contains(api.second.id) == false, "and taken away again")
    mate.relaunch()
    Check.equal(mate.store.plan, store.plan, "the lists are there before the server answers")
    problem = await session.delete(store.plan.project(named: "Site")!)
    await mate.run()
    Check.expect(problem == nil && mate.store.plan.projects.isEmpty && mate.task(task.id)?.project == nil && mate.task(task.id) != nil, "a deleted project leaves its tasks without one")

    Check.suite("Editing a project") {
        let ana = TeamPerson(id: UUID(), name: "Ana Reis")
        let project = TeamProject(id: UUID(), name: "Site", description: "Text", status: .started, leadId: ana.id, startOn: nil, targetOn: nil, teamIds: [])
        func changes(_ project: TeamProject?, _ name: String, _ status: TeamProject.Status, _ lead: UUID?) -> [String: Any] {
            TeamProjectForm.changes(project, name: name, details: project?.description ?? "", status: status, lead: lead, start: nil, target: nil)
        }
        Check.expect(changes(project, "Site", .started, ana.id).isEmpty && changes(nil, "Site", .backlog, nil).keys.sorted() == ["name"], "only what changed is sent")
        let sent = changes(project, "Site", .paused, nil)
        Check.expect(sent.count == 2 && sent["status"] as? String == "paused" && sent["leadId"] is NSNull, "and a removed lead is cleared")
        Check.expect(project.summary(people: [ana]) == "Started · Led by Ana Reis" && project.summary(people: []) == "Started · Led by Someone outside this team", "the page sums it up")
    }

    Check.suite("Days without a time") {
        func calendar(_ zone: String, _ id: Calendar.Identifier = .gregorian) -> Calendar { var c = Calendar(identifier: id); c.timeZone = TimeZone(identifier: zone)!; return c }
        let day = try! JSONDecoder().decode(CalendarDay.self, from: Data(#""2026-03-29""#.utf8))
        let zones = ["Pacific/Kiritimati", "Asia/Kolkata", "Europe/Berlin", "America/Los_Angeles", "Pacific/Pago_Pago"].map { calendar($0) } + [calendar("Asia/Bangkok", .buddhist)]
        Check.expect(zones.allSatisfy { CalendarDay(day.date(calendar: $0)!, calendar: $0) == day }, "a day is the same in every time zone and calendar")
        Check.expect(try! JSONDecoder().decode(CalendarDay.self, from: Data(#""soon""#.utf8)).date() == nil, "text that is not a day has no date")
    }
}

/// Also called with an owner and a member on a disposable server.
@MainActor
func planScenarios(_ name: String, team: WorkspaceTeam, other: WorkspaceTeam, owner: TeamTaskAPI & TeamPlanAPI, member: TeamTaskAPI & TeamPlanAPI) async {
    Check.suite("Team labels and projects — \(name)") {}
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FoglioPlan-\(UUID())")
    defer { try? FileManager.default.removeItem(at: folder) }
    let mac = TestMac(folder, team, member), task = TaskItem(label: "Plan check", project: "Plan site", labels: ["Plan one", "plan TWO"])
    do {
        await mac.run()
        let two: TeamLabel = try await owner.add(team: team.id, id: UUID(), fields: ["name": "Plan two", "color": Mark.pink.code])
        mac.store.addTask(task); await mac.run()
        Check.expect(mac.task(task.id)?.labels == ["Plan one", "Plan two"] && mac.store.plan.label(named: "plan two") == two && mac.store.plan.label(named: "Plan one") != nil, "labels arrive with their colors and spelling")
        let renamed: TeamLabel = try await member.edit(team: team.id, id: two.id, fields: ["name": "Plan 2", "color": NSNull()])
        await mac.run()
        Check.expect(renamed == TeamLabel(id: two.id, name: "Plan 2") && mac.task(task.id)?.labels == ["Plan one", "Plan 2"], "a member can edit one")
        try await member.delete(TeamLabel.self, team: team.id, id: two.id)
        await mac.run()
        Check.expect(mac.task(task.id)?.labels == ["Plan one"] && !mac.store.plan.labels.contains { $0.id == two.id }, "and delete it")

        let site = mac.store.plan.project(named: "plan site")!
        let lead = try await owner.members(team: team.id).first { $0.isCurrentUser }!.id
        let edited: TeamProject = try await member.edit(team: team.id, id: site.id, fields: ["name": "Plan page", "description": "All of it", "status": "started", "leadId": lead.uuidString,
                                                                                               "startOn": "2026-03-01", "targetOn": "2026-04-30"])
        await mac.run()
        Check.expect(edited.leadId == lead && edited.startOn?.text == "2026-03-01" && mac.store.plan.project(named: "Plan page") == edited && mac.task(task.id)?.project == "Plan page", "a member can edit a project")
        let shared = try await owner.share(team: team.id, project: site.id, with: other.id)
        Check.expect(Set(shared.teamIds) == [team.id, other.id], "an owner can share it with another team")
        try await owner.unshare(team: team.id, project: site.id, from: other.id)
        do { try await member.delete(TeamProject.self, team: team.id, id: site.id); Check.expect(false, "a member cannot delete a project") } catch let error as WorkspaceError { Check.expect(error.status == 403, "a member cannot delete a project") }
        try await owner.delete(TeamProject.self, team: team.id, id: site.id)
        await mac.run()
        Check.expect(mac.store.plan.project(named: "Plan page") == nil && mac.task(task.id)?.project == nil, "an owner can")
        mac.store.deleteTask(id: task.id); await mac.run()
    } catch { Check.expect(false, "labels and projects failed — \(error.localizedDescription)") }
}
#endif
