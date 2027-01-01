import AppKit
import SwiftUI
@testable import FoglioCore

/// Opt-in layout checks; all data and preferences are isolated from the app.
@MainActor
func renderSettingsPreviewsIfRequested() {
    guard let path = ProcessInfo.processInfo.environment["FOGLIO_SETTINGS_PREVIEWS"] else { return }
    Typo.registerBundledFonts()
    let output = URL(fileURLWithPath: path)
    try! FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("foglio-settings-preview-\(UUID())")
    let suite = "FoglioSettingsPreview-\(UUID())"
    let defaults = UserDefaults(suiteName: suite)!
    defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
    let store = Store(root: root); store.load()
    let state = AppState(defaults: defaults); state.section = .settings
    state.agentConnectorStatus = .connected(allowEdits: false)
    state.agentConnectorEnabled = true
    let calendar = CalendarSource(defaults: defaults, cacheRoot: root.appendingPathComponent("calendar"))
    func render<Content: View>(_ name: String, width: CGFloat = 1200, height: CGFloat = 860, loading: TimeInterval = 0.15, content: Content) {
        let host = NSHostingView(rootView: content)
        let window = ActiveWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(loading)); host.layoutSubtreeIfNeeded()
        if ProcessInfo.processInfo.environment["FOGLIO_PAGE_PREVIEW_LIVE"] != nil, let image = liveImage(of: window) {
            try! NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name + ".png"))
        } else if let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try! bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name + ".png"))
        }
        window.close()
    }
    #if FOGLIO_DEV
    // The checks have no icon of their own, and Welcome shows the app's.
    if let icon = NSImage(contentsOfFile: "build/Foglio.icns") { NSApplication.shared.applicationIconImage = icon }
    let api = FixtureWorkspaceAPI()
    let session = WorkspaceSession(state: state, personal: store, defaults: defaults, api: api)
    for mode in [ThemeMode.dark, .light] {
        state.themeMode = mode
        render("welcome-" + mode.rawValue, width: 900, height: 700,
               content: WorkspaceWelcome(session: session).environment(\.theme, state.theme))
        for action in [OrganizationForm.Mode.create, .join] {
            render(action.title + "-" + mode.rawValue, width: 900, height: 700,
                   content: WorkspaceWelcome(session: session, form: action).environment(\.theme, state.theme)
                    .preferredColorScheme(state.theme.isDark ? .dark : .light))
        }
        session.message = "The team server is not running."
        render("welcome-offline-" + mode.rawValue, width: 900, height: 700,
               content: WorkspaceWelcome(session: session).environment(\.theme, state.theme))
        session.message = nil
    }
    renderSignInPreviews(state: state, store: store, defaults: defaults) { render($0, width: $1, height: 700, content: $2) }
    state.section = .settings
    func open(_ team: WorkspaceTeam) {
        Task { await session.perform(.list, selecting: team.id) }
        let deadline = Date().addingTimeInterval(2)
        while session.activeTeam != team && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        precondition(session.activeTeam == team)
    }
    let older = root.appendingPathComponent("teams/\(api.third.id)/notes")
    try! FileManager.default.createDirectory(at: older, withIntermediateDirectories: true)
    let draft = Note(title: "Questions for the review", body: "Which parts should wait for the next release?")
    try! NoteFile.encode(draft).write(to: older.appendingPathComponent("questions.md"), atomically: true, encoding: .utf8)
    open(api.third)
    for mode in [ThemeMode.dark, .light] {
        state.themeMode = mode
        state.section = .notes
        render("older-notes-" + mode.rawValue, width: 900, height: 700,
               content: MainWindowView(state: state, store: session.store, calendar: calendar).environment(session))
    }
    open(api.first)
    // The history below shows the same people, because the session keeps this list.
    let maya = UUID(), ben = UUID()
    func member(_ name: String, _ role: String = "member", id: UUID = UUID()) -> OrganizationMember {
        OrganizationMember(userId: id, role: role, joinedAt: Date(), isCurrentUser: id == maya, name: name)
    }
    api.directory[api.organizations[0].id] = [member("Maya Collins", "owner", id: maya), member("Theo Park", "admin"), member("Ben Ortiz", id: ben),
                                              member("Ines Duarte"), member("Noor Haddad"), member("Lena Fischer"), member("Sam Okafor")]
    api.directory[api.organizations[1].id] = [member("Lena Fischer", "owner"), member("Maya Collins", id: maya)]
    for mode in [ThemeMode.dark, .light] {
        state.themeMode = mode
        session.manageOrganizations()
        render("memberships-" + mode.rawValue, width: 900, height: 700,
               content: MainWindowView(state: state, store: session.store, calendar: calendar).environment(session))
        state.section = .notes
        render("team-" + mode.rawValue, width: 900, height: 700,
               content: MainWindowView(state: state, store: session.store, calendar: calendar).environment(session))
    }
    let team = session.store
    for (label, status) in [("Search team members", TaskWorkflow.inProgress), ("Keep working offline", .inProgress), ("Refresh the download page", .todo), ("Join a team from a link", .done)] {
        let item = TaskItem(label: label, meta: "Find a teammate by name when assigning a task.", type: .story)
        team.addTask(item); team.setWorkflow(taskId: item.id, status: status)
    }
    api.accounts = [GitHubAccount(id: 70, name: "north-studio", suspended: false, settingsUrl: "https://github.com/settings/installations/70", repositories: [
        SharedRepository(id: 7, name: "north-studio/journal", isPrivate: true), SharedRepository(id: 8, name: "north-studio/website", isPrivate: false),
        SharedRepository(id: 9, name: "north-studio/hosting", isPrivate: true)])]
    var ready = false
    let deadline = Date().addingTimeInterval(7)
    Task { await session.syncTasks(); _ = await session.loadGitHub(); _ = await session.show(true, repository: 7); ready = true }
    while !ready && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    func pull(_ number: Int, _ title: String, _ status: String, _ review: String) -> TaskPullRequest {
        TaskPullRequest(repositoryId: 7, repository: "north-studio/journal", number: number, title: title,
                        url: "https://github.com/north-studio/journal/pull/\(number)", state: status, review: review)
    }
    let named = Dictionary(uniqueKeysWithValues: team.tasks.map { ($0.label, $0) })
    let example = named["Search team members"]!
    team.pullRequests = [
        example.id: [pull(128, "Add the member search endpoint", "open", "approved"), pull(131, "Search members in the sidebar", "open", "changes_requested")],
        named["Keep working offline"]!.id: [pull(133, "Queue edits while offline", "draft", "none")],
        named["Refresh the download page"]!.id: [pull(135, "Rewrite the download page", "open", "none")],
        named["Join a team from a link"]!.id: [pull(119, "Accept invite links", "merged", "approved")]
    ]
    let edits = [
        (maya, 0.5, #"{"field":"dueAt","old":null,"new":"2027-01-15T11:00:00Z"},{"field":"dueOn","old":null,"new":"2027-01-15"}"#),
        (maya, 0.7, #"{"field":"trashed","old":true,"new":false}"#), (ben, 0.8, #"{"field":"trashed","old":false,"new":true}"#),
        (ben, 1.0, #"{"field":"description","old":null,"new":null}"#), (maya, 3, #"{"field":"assignee","old":null,"new":"\#(ben)"},{"field":"labels","old":[],"new":["Design"]}"#),
        (ben, 26, #"{"field":"title","old":"Search the people in a team","new":"Search team members"},{"field":"priority","old":0,"new":2}"#),
        (maya, 49, #"{"field":"blockedBy","old":[],"new":[{"id":"\#(ben)","ticketNumber":4}]}"#),
        (ben, 72, #"{"field":"status","old":{"id":"todo","name":"To do"},"new":{"id":"in_progress","name":"In progress"}}"#), (maya, 96, "")]
    api.histories[example.id] = #"{"hasMore":false,"history":["# + edits.enumerated().map { index, edit in
        #"{"seq":\#(edits.count - index),"action":"\#(edit.2.isEmpty ? "created" : "edited")","actorId":"\#(edit.0)","occurredAt":"\#(Clock.now().addingTimeInterval(-3600 * edit.1).formatted(.iso8601))","changes":[\#(edit.2)]}"#
    }.joined(separator: ",") + "]}"
    for mode in [ThemeMode.dark, .light] {
        state.themeMode = mode
        render("history-" + mode.rawValue, width: 460, height: 620,
               content: HistorySection(taskID: example.id, session: session).padding(24).frame(width: 460, height: 620, alignment: .top)
                   .environment(\.theme, state.theme).background(state.theme.raised).preferredColorScheme(state.theme.isDark ? .dark : .light))
        state.section = .tasks
        render("pull-requests-board-" + mode.rawValue, width: 1280, height: 640,
               content: MainWindowView(state: state, store: team, calendar: calendar).environment(session))
        for (name, item, width) in [("", example, CGFloat(1040)), ("-narrow", example, 760)] {
            render("pull-requests-editor\(name)-" + mode.rawValue, width: width, height: 780,
                   content: TaskDetailEditor(task: item, isNew: false, store: team, theme: state.theme, onClose: {}, onDelete: {})
                       .environment(\.theme, state.theme).environment(session).background(state.theme.raised))
        }
        for width in [CGFloat(900), 640] {
            render("integrations-\(Int(width))-" + mode.rawValue, width: width, height: 620,
                   content: SettingsView(state: state, store: team, initialPane: .integrations).environment(\.theme, state.theme).environment(session))
        }
    }
    let server = try! api.server(api.first.id)
    server.columns.insert(["id": "review", "name": "In review", "category": "inProgress", "color": "#8b5cf6"], at: 3)
    server.columns.insert(["id": "ready", "name": "Ready to release", "category": "inProgress"], at: 4)
    server.columns.append(["id": "canceled", "name": "Canceled", "category": "canceled"])
    server.announceColumns()
    // The editors above were never closed, and an open task holds back sync.
    team.editingTaskIds = []
    ready = false
    Task {
        await session.syncTasks()
        for (label, status) in [("Search team members", "review"), ("Refresh the download page", "ready"), ("Print the old handbook", "canceled")] {
            if !team.tasks.contains(where: { $0.label == label }) { team.addTask(TaskItem(label: label)) }
            team.setStatus(taskId: team.tasks.first { $0.label == label }!.id, statusID: status)
        }
        await session.syncTasks(); ready = true
    }
    while !ready { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    for mode in [ThemeMode.dark, .light] {
        state.themeMode = mode
        for (name, layout, width) in [("board", TaskLayout.board, CGFloat(1840)), ("board-narrow", .board, 760), ("list", .list, 900)] {
            state.taskLayout = layout
            render("team-statuses-\(name)-" + mode.rawValue, width: width, height: 640,
                   content: MainWindowView(state: state, store: team, calendar: calendar).environment(session))
        }
        for role in ["owner", "member"] {
            let reader = FixtureWorkspaceAPI(); reader.organizations[0] = Organization(id: UUID(), name: "North Studio", role: role, teams: [reader.first])
            let other = WorkspaceSession(state: state, personal: store, defaults: defaults, api: reader)
            Task { await other.perform(.list, selecting: reader.first.id) }
            while other.activeTeam == nil || other.store.statuses.isEmpty { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            state.section = .settings
            render("status-settings-\(role)-" + mode.rawValue, width: 900, height: 460,
                   content: SettingsView(state: state, store: team, initialPane: .workflow).environment(\.theme, state.theme).environment(other))
            state.section = .tasks
        }
        render("status-manager-" + mode.rawValue, width: 600, height: 620, content: TaskStatusManager(store: team, theme: state.theme, editing: session.statusEditing))
        render("status-manager-edit-" + mode.rawValue, width: 600, height: 620,
               content: TaskStatusManager(store: team, theme: state.theme, editing: session.statusEditing, renaming: team.statuses.first { $0.id == "review" }))
        render("status-delete-" + mode.rawValue, width: 400, height: 260,
               content: TaskStatusDeletion(status: team.statuses.first { $0.id == "canceled" }!, store: team, theme: state.theme, editing: session.statusEditing))
    }
    let lead = OrganizationMember(userId: UUID(), role: "member", joinedAt: Date(), isCurrentUser: false, name: "Maya Chen", email: "maya@north.example")
    server.people = [lead]
    ready = false
    Task {
        for (name, mark) in [("Design", Mark.violet), ("Offline", .teal), ("Release", .amber)] { _ = await session.save(TeamLabel.self, id: nil, fields: ["name": name, "color": mark.code]) }
        _ = await session.save(TeamLabel.self, id: nil, fields: ["name": "Research"])
        _ = await session.save(TeamProject.self, id: nil, fields: ["name": "Member directory", "description": "Find anyone in the organization by name or team.", "status": "started",
                                                                    "leadId": lead.id.uuidString, "startOn": "2026-03-02", "targetOn": "2026-04-17"])
        _ = await session.save(TeamProject.self, id: nil, fields: ["name": "Handbook", "status": "planned"])
        for (label, names) in [("Search team members", ["Design", "Research"]), ("Keep working offline", ["Offline"]), ("Refresh the download page", ["Release", "Design"])] {
            guard var task = team.tasks.first(where: { $0.label == label }) else { continue }
            task.labels = names; task.project = "Member directory"
            team.update(task)
        }
        // Around today, so that one of them runs.
        for (name, from) in [(nil, -16), ("Member search", -2), (nil, 12)] as [(String?, Int)] {
            let days = [from, from + 13].map { CalendarDay(Calendar.current.date(byAdding: .day, value: $0, to: Clock.now())!).text }
            _ = await session.save(TeamCycle.self, id: nil, fields: ["name": name ?? NSNull(), "startsOn": days[0], "endsOn": days[1]])
        }
        for (index, id) in team.tasks.map(\.id).enumerated() {
            guard var task = team.tasks.first(where: { $0.id == id }) else { continue }
            task.cycleID = team.plan.cycles[index % 3 == 0 ? 0 : 1].id
            team.update(task)
        }
        await session.syncTasks(); await session.loadPeople(); ready = true
    }
    while !ready { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    for mode in [ThemeMode.dark, .light] {
        state.themeMode = mode; state.taskLayout = .board; state.section = .tasks; state.taskProject = "Member directory"
        for (name, width) in [("", CGFloat(1280)), ("-narrow", 760)] {
            render("project-page\(name)-" + mode.rawValue, width: width, height: 560, content: MainWindowView(state: state, store: team, calendar: calendar).environment(session))
        }
        state.taskProject = nil
        let project = team.plan.project(named: "Member directory")!
        render("project-form-" + mode.rawValue, width: 520, height: 600, content: TeamProjectForm(session: session, theme: state.theme, project: project))
        render("project-new-" + mode.rawValue, width: 520, height: 480, content: TeamProjectForm(session: session, theme: state.theme))
        render("labels-" + mode.rawValue, width: 520, height: 560, content: TeamLabelManager(session: session, theme: state.theme, editing: team.plan.labels[1]))
        render("cycles-" + mode.rawValue, width: 560, height: 580, content: TeamCycleManager(session: session, theme: state.theme))
        render("cycle-edit-" + mode.rawValue, width: 560, height: 580, content: TeamCycleManager(session: session, theme: state.theme, editing: team.plan.cycles[1]))
        render("cycle-task-" + mode.rawValue, width: 900, height: 620, content: TaskDetailEditor(task: team.tasks.first { $0.label == "Keep working offline" }!, isNew: false, store: team, theme: state.theme, onClose: {}, onDelete: {}).environment(\.theme, state.theme).environment(session).background(state.theme.raised))
        state.section = .settings
        render("label-settings-" + mode.rawValue, width: 900, height: 620, content: SettingsView(state: state, store: team, initialPane: .workflow).environment(\.theme, state.theme).environment(session))
        state.section = .tasks
    }
    state.taskLayout = .board
    let people = [("Maya Chen", "maya@north.example"), ("Ben Ortiz", "ben@north.example"), ("Ben Ortiz", "ben.o@north.example"),
                  ("Amber Lind", "amber@north.example"), ("Ruben Marsh", "ruben@north.example"), (nil, nil), ("Dana Kaur", "dana@north.example")].enumerated().map {
        TeamPerson(id: $0 == 0 ? api.me : UUID(uuidString: "3F2A000\($0)-0000-4000-8000-000000000000")!, name: $1.0, email: $1.1, isCurrentUser: $0 == 0)
    }
    _ = team.setPeople(people); _ = team.setPeople(people.dropLast())
    try! api.server(session.activeTeam!.id).people = people.dropLast().map {
        OrganizationMember(userId: $0.id, role: "member", joinedAt: Date(timeIntervalSince1970: 1_790_000_000), isCurrentUser: $0.isCurrentUser, name: $0.name, email: $0.email)
    }
    for (label, person) in zip(["Search team members", "Refresh the download page", "Keep working offline", "Join a team from a link", "Print the old handbook"], [1, 2, 6, 0, 5]) {
        var task = team.tasks.first { $0.label == label }!
        team.assign(.person(people[person].id), to: &task)
        team.update(task)
    }
    for mode in [ThemeMode.dark, .light] {
        state.themeMode = mode; state.taskGrouping = .assignee
        for (name, width) in [("", CGFloat(1500)), ("-narrow", 760)] {
            render("assignee-board\(name)-" + mode.rawValue, width: width, height: 760,
                   content: MainWindowView(state: state, store: team, calendar: calendar).environment(session))
        }
        state.taskGrouping = .none
        func panel(_ query: String, _ person: Int?) -> DropdownPanel {
            func panel(_ options: [DropdownOption]) -> DropdownPanel {
                DropdownPanel(title: "Assignee", theme: mode.theme, search: "Find a person", bestFirst: true, options: options, close: {})
            }
            let all = panel(PersonField.options(store: team, selection: person.map { .person(people[$0].id) } ?? .nobody) { _ in })
            return panel(all.rows(matching: query))
        }
        render("assignee-picker-" + mode.rawValue, width: 940, height: 350, content:
            HStack(alignment: .top, spacing: 20) { panel("", nil); panel("", 2); panel("be", nil) }
                .padding(20).frame(width: 940, height: 350, alignment: .top).background(mode.theme.bg))
        for (name, label) in [("left", "Keep working offline"), ("same-name", "Search team members")] {
            render("assignee-editor-\(name)-" + mode.rawValue, width: 420, height: 560,
                   content: TaskDetailEditor(task: team.tasks.first { $0.label == label }!, isNew: false, store: team, theme: mode.theme, onClose: {}, onDelete: {})
                       .environment(\.theme, mode.theme).background(mode.theme.raised))
        }
    }
    server.people = people.dropLast().map { OrganizationMember(userId: $0.id, role: "member", joinedAt: Clock.now(), isCurrentUser: $0.isCurrentUser, name: $0.name, email: $0.email) }
    // The editors above were never closed.
    team.editingTaskIds = []
    ready = false
    Task {
        for label in ["Print the old handbook", "Refresh the download page", "Keep working offline"] { team.deleteTask(id: team.tasks.first { $0.label == label }!.id) }
        await session.syncTasks(); ready = true
    }
    while !ready { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    func deletedTasks(_ name: String, width: CGFloat, height: CGFloat) {
        for mode in [ThemeMode.dark, .light] {
            state.themeMode = mode; state.section = .tasks; state.showingDeletedTasks = true
            if name == "filtered" { state.search = "handbook 2" }
            render("deleted-tasks-\(name)-" + mode.rawValue, width: width, height: height, loading: 1.5, content: MainWindowView(state: state, store: team, calendar: calendar).environment(session))
        }
    }
    team.taskDetails[example.id] = TeamTaskDetails(createdBy: people[1].id, startedAt: Clock.now().addingTimeInterval(-9 * 86400), canceledAt: Clock.now().addingTimeInterval(-86400))
    deletedTasks("wide", width: 1100, height: 420); deletedTasks("narrow", width: 760, height: 420); deletedTasks("filtered", width: 900, height: 420)
    api.offline = true
    deletedTasks("offline", width: 900, height: 420)
    api.offline = false
    state.showingDeletedTasks = false
    for mode in [ThemeMode.dark, .light] {
        render("task-details-" + mode.rawValue, width: 1040, height: 620,
               content: TaskDetailEditor(task: team.tasks.first { $0.id == example.id }!, isNew: false, store: team, theme: mode.theme, onClose: {}, onDelete: {})
                   .environment(\.theme, mode.theme).background(mode.theme.raised))
    }
    renderCommentPreviews(team.tasks.first { $0.label == "Search team members" }!, session: session, api: api) {
        render($0, width: $1, height: $2, content: $3)
    }
    api.accounts = []
    for (name, wait) in [("empty", false), ("waiting", true)] {
        ready = false
        Task { _ = await session.loadGitHub(); session.waitingForGitHub = wait; ready = true }
        while !ready { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        render("integrations-\(name)", width: 900, height: 420,
               content: SettingsView(state: state, store: team, initialPane: .integrations).environment(\.theme, state.theme).environment(session))
    }
    renderInboxPreviews(session: session, api: api, calendar: calendar) { render($0, width: $1, height: $2, content: $3) }
    session.usePersonal()
    state.section = .settings
    #endif
    for mode in ThemeMode.allCases {
        state.themeMode = mode
        render("appearance-" + mode.rawValue, content: SettingsView(state: state, store: store))
    }
    var panes = SettingsPane.allCases
    #if FOGLIO_DEV
    panes.removeAll { $0 == .account || $0 == .organizations || $0 == .integrations }
    #endif
    for mode in [ThemeMode.dark, .light] {
        state.themeMode = mode
        for pane in panes.filter({ $0 != .appearance }) {
            render(pane.rawValue + "-" + mode.rawValue, content: SettingsView(state: state, store: store, initialPane: pane))
        }
    }
    state.themeMode = .dark
    for pane in panes {
        render(pane.rawValue + "-compact", width: 700, height: 740,
               content: SettingsView(state: state, store: store, initialPane: pane))
    }
    render("settings-window", width: 1600, height: 940, content: MainWindowView(state: state, store: store, calendar: calendar))
    print("Settings previews saved to \(path)")
}

#if FOGLIO_DEV
/// Every page someone can see while signing in, with example people.
@MainActor
private func renderSignInPreviews(state: AppState, store: Store, defaults: UserDefaults, render: (String, CGFloat, AnyView) -> Void) {
    let long = Account(name: "Alexandria Montgomery-Fitzwilliam of North Studio", email: "alexandria.montgomery-fitzwilliam@international.example.com")
    func wait(_ done: () -> Bool) {
        let deadline = Date().addingTimeInterval(2)
        while !done() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        precondition(done())
    }
    func page(_ name: String, saved: Account? = nil, width: CGFloat = 900, _ prepare: (WorkspaceSession, FixtureSignIn, FixtureWorkspaceAPI) -> Void) {
        let api = FixtureWorkspaceAPI(), service = FixtureSignIn(saved: saved)
        api.organizations = []
        let session = WorkspaceSession(state: state, personal: store, defaults: defaults, api: api, signIn: SignIn(service: service))
        prepare(session, service, api)
        for mode in [ThemeMode.dark, .light] {
            state.themeMode = mode
            render("sign-in-\(name)-\(mode.rawValue)", width, AnyView(WorkspaceWelcome(session: session).environment(\.theme, state.theme)
                .preferredColorScheme(state.theme.isDark ? .dark : .light)))
        }
        session.signIn?.cancel()
        service.held = false
    }
    func load(_ session: WorkspaceSession) {
        var done = false
        Task { await session.findTeams(); done = true }
        wait { done }
    }
    page("welcome") { _, _, _ in }
    defaults.set(true, forKey: "teamsWithoutAccount")
    page("teams-behind") { _, _, _ in }
    defaults.removeObject(forKey: "teamsWithoutAccount")
    for problem in [SignIn.Problem.cancelled, .offline, .unavailable] {
        page("\(problem)") { session, service, _ in
            service.result = .failure(problem)
            Task { await session.startSignIn() }
            wait { session.signIn?.problem != nil }
        }
    }
    page("ended", saved: FixtureSignIn.maya) { session, _, _ in session.signIn?.end() }
    page("waiting") { session, service, _ in
        service.pending = true
        Task { await session.startSignIn() }
        wait { session.signIn?.waiting == true }
    }
    page("signed-in", saved: FixtureSignIn.maya) { session, _, _ in load(session) }
    page("signed-in-narrow", saved: long, width: 480) { session, _, _ in load(session) }
    for (name, saved, width) in [("in", FixtureSignIn.maya as Account?, CGFloat(900)), ("in-narrow", long, 640), ("out", nil, 900)] {
        let session = WorkspaceSession(state: state, personal: store, defaults: defaults, api: FixtureWorkspaceAPI(), signIn: SignIn(service: FixtureSignIn(saved: saved)))
        for mode in [ThemeMode.dark, .light] {
            state.themeMode = mode
            render("account-\(name)-\(mode.rawValue)", width, AnyView(SettingsView(state: state, store: store, initialPane: .account)
                .environment(\.theme, state.theme).environment(session)))
        }
    }
    let day = 86_400.0, joined = Date(timeIntervalSince1970: 1_790_000_000)
    func members(_ roles: [(String, String?)], you: Int) -> [OrganizationMember] {
        roles.enumerated().map { index, person in
            OrganizationMember(userId: UUID(uuidString: ["3F2A", "91C4", "B07E", "5D18"][index] + "0000-0000-4000-8000-000000000000")!, role: person.0,
                               joinedAt: joined + Double(index) * 9 * day, isCurrentUser: index == you, name: person.1,
                               email: person.1.map { $0.split(separator: " ")[0].lowercased() + "@example.com" })
        }
    }
    let named = [("owner", "Maya Collins"), ("admin", "Theo Park"), ("member", "Alexandria Montgomery-Fitzwilliam of North Studio"), ("member", "Ines Duarte")]
    let unnamed = named.map { ($0.0, nil as String?) }
    for (name, role, list, width) in [("owner", "owner", members(unnamed, you: 0), CGFloat(900)), ("member", "member", members(unnamed, you: 2), 900),
                                      ("named", "owner", members(named, you: 0), 900), ("named-narrow", "admin", members(named, you: 1), 640),
                                      ("alone", "owner", Array(members(unnamed, you: 0).prefix(1)), 900), ("offline", "owner", [], 900)] {
        let api = FixtureWorkspaceAPI(), organization = Organization(id: UUID(), name: "North Studio", role: role, teams: [api.first])
        api.directory[organization.id] = list
        api.offline = name == "offline"
        let session = WorkspaceSession(state: state, personal: store, defaults: defaults, api: api)
        var done = api.offline
        if !done { Task { _ = await session.loadMembers(of: organization.id); done = true } }
        wait { done }
        for mode in [ThemeMode.dark, .light] {
            state.themeMode = mode
            render("members-\(name)-\(mode.rawValue)", width, AnyView(ScrollView {
                OrganizationMembers(session: session, organization: organization) {}.frame(maxWidth: 720).padding(24)
            }.background(state.theme.page).environment(\.theme, state.theme)))
        }
    }
    page("server-down", saved: FixtureSignIn.maya) { session, _, api in api.offline = true; load(session) }
    for (name, list, width, scale) in [("named", members(named, you: 0), CGFloat(720), 1.0), ("unnamed", members(unnamed, you: 0), 720, 1),
                                       ("narrow", members(named, you: 0), 400, 1), ("large", members(named, you: 0), 720, 1.3)] {
        let api = FixtureWorkspaceAPI()
        api.organizations = [Organization(id: UUID(), name: "North Studio", role: "owner", teams: [api.first]),
                             Organization(id: UUID(), name: "Field Journal", role: "member", teams: [api.third])]
        api.directory = [api.organizations[0].id: list, api.organizations[1].id: Array(list.prefix(2))]
        let session = WorkspaceSession(state: state, personal: store, defaults: defaults, api: api)
        var done = false
        Task { await session.perform(.list); await session.loadAllMembers(); done = true }
        wait { done }
        state.appearance.textScale = scale
        for mode in [ThemeMode.dark, .light] {
            state.themeMode = mode
            render("member-avatars-\(name)-\(mode.rawValue)", width, AnyView(ScrollView {
                OrganizationsPage(session: session).frame(maxWidth: 720).padding(24)
            }.background(state.theme.page).environment(\.theme, state.theme)))
        }
    }
    state.appearance.textScale = 1
}
#endif
