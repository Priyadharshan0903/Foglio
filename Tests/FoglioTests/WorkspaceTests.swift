#if FOGLIO_DEV
import CryptoKit
import Foundation
@testable import FoglioCore

final class FixtureWorkspaceAPI: WorkspaceAPI {
    let first = WorkspaceTeam(id: UUID(), name: "Platform", ticketKey: "PLAT")
    let second = WorkspaceTeam(id: UUID(), name: "Design", ticketKey: "DSN")
    let third = WorkspaceTeam(id: UUID(), name: "Editorial", ticketKey: "EDIT")
    lazy var organizations = [
        Organization(id: UUID(), name: "North Studio", role: "owner", teams: [first, second]),
        Organization(id: UUID(), name: "Field Journal", role: "member", teams: [third])
    ]
    var calls = 0
    var offline = false
    /// The server refuses the sign-in.
    var expired = false
    private func check() throws {
        if offline { throw URLError(.cannotConnectToHost) }
        if expired { throw WorkspaceError(status: 401, message: "Sign in again.") }
    }

    func memberships(_ action: WorkspaceAction) async throws -> Memberships {
        calls += 1
        try check()
        let id: UUID?
        switch action {
        case .list: id = nil
        case .create: id = first.id
        case .addTeam: id = second.id
        case .join(let code):
            guard code == "fixture" else { throw WorkspaceError(message: "Invalid invite") }
            id = third.id
        case .renameOrganization, .renameTeam, .leaveOrganization, .leaveTeam:
            try change(action)
            id = nil
        }
        return Memberships(organizations: organizations, selectedTeamId: id)
    }

    /// What the server does to the caller's own memberships. Its owner cannot leave.
    private func change(_ action: WorkspaceAction) throws {
        try answer()
        func with(_ teams: [WorkspaceTeam], _ organization: Organization) -> Organization {
            Organization(id: organization.id, name: organization.name, role: organization.role, teams: teams)
        }
        switch action {
        case let .renameOrganization(id, name):
            organizations = organizations.map { $0.id == id ? Organization(id: id, name: name, role: $0.role, teams: $0.teams) : $0 }
        case let .renameTeam(id, name):
            organizations = organizations.map { organization in
                with(organization.teams.map { $0.id == id ? WorkspaceTeam(id: id, name: name, ticketKey: $0.ticketKey) : $0 }, organization)
            }
        case let .leaveOrganization(id):
            guard !organizations.contains(where: { $0.id == id && $0.role == "owner" }) else {
                throw WorkspaceError(inputRejected: true, status: 409, message: "Make someone else the owner first.")
            }
            organizations.removeAll { $0.id == id }
        case let .leaveTeam(id):
            organizations = organizations.map { organization in with(organization.teams.filter { $0.id != id }, organization) }
        case .list, .create, .addTeam, .join: break
        }
    }

    func invite(team: UUID) async throws -> String { "fixture" }

    var directory: [UUID: [OrganizationMember]] = [:]
    /// Answers the next change with this, as when someone else was faster.
    var refusal: WorkspaceError?
    func members(organization: UUID) async throws -> [OrganizationMember] {
        try check()
        guard let list = directory[organization] else { throw WorkspaceError(status: 403, message: "No access") }
        return list
    }
    /// A new owner makes the caller an admin, as the server does.
    func changeRole(organization: UUID, member: UUID, to role: String) async throws {
        try answer()
        directory[organization] = directory[organization]?.map {
            let new = $0.id == member ? role : (role == "owner" && $0.isCurrentUser ? "admin" : $0.role)
            return OrganizationMember(userId: $0.userId, role: new, joinedAt: $0.joinedAt, isCurrentUser: $0.isCurrentUser, name: $0.name, email: $0.email)
        }
        guard role == "owner" else { return }
        organizations = organizations.map { $0.id == organization ? Organization(id: $0.id, name: $0.name, role: "admin", teams: $0.teams) : $0 }
    }
    func removeMember(organization: UUID, member: UUID) async throws {
        try answer()
        directory[organization]?.removeAll { $0.id == member }
    }
    func addMember(team: UUID, member: UUID) async throws {
        try answer()
        let onTeam = try server(team)
        guard !onTeam.people.contains(where: { $0.id == member }),
              let person = directory.values.joined().first(where: { $0.id == member }) else { return }
        onTeam.people.append(person)
    }
    func removeMember(team: UUID, member: UUID) async throws {
        try answer()
        try server(team).people.removeAll { $0.id == member }
    }
    private func answer() throws {
        try check()
        defer { refusal = nil }
        if let refusal { throw refusal }
    }

    private var servers: [UUID: FakeTeamServer] = [:]
    func server(_ team: UUID) throws -> FakeTeamServer {
        try check()
        if servers[team] == nil { servers[team] = FakeTeamServer() }
        return servers[team]!
    }
    func statuses(team: UUID) async throws -> [TaskBoardStatus] { try await server(team).statuses(team: team) }
    func addStatus(team: UUID, fields: [String: Any]) async throws -> [TaskBoardStatus] {
        try answer()
        return try await server(team).addStatus(team: team, fields: fields)
    }
    func editStatus(team: UUID, id: String, fields: [String: Any]) async throws -> [TaskBoardStatus] {
        try answer()
        return try await server(team).editStatus(team: team, id: id, fields: fields)
    }
    func deleteStatus(team: UUID, id: String, movingTasksTo destination: String?) async throws {
        try answer()
        try await server(team).deleteStatus(team: team, id: id, movingTasksTo: destination)
    }
    func plan(team: UUID) async throws -> TeamPlan { try await server(team).plan(team: team) }
    func add<Item: TeamPlanItem>(team: UUID, id: UUID, fields: [String: Any]) async throws -> Item {
        try answer()
        return try await server(team).add(team: team, id: id, fields: fields)
    }
    func edit<Item: TeamPlanItem>(team: UUID, id: UUID, fields: [String: Any]) async throws -> Item {
        try answer()
        return try await server(team).edit(team: team, id: id, fields: fields)
    }
    func delete<Item: TeamPlanItem>(_ type: Item.Type, team: UUID, id: UUID) async throws {
        try answer()
        try await server(team).delete(type, team: team, id: id)
    }
    func share(team: UUID, project: UUID, with other: UUID) async throws -> TeamProject {
        try answer()
        return try await server(team).share(team: team, project: project, with: other)
    }
    func unshare(team: UUID, project: UUID, from other: UUID) async throws {
        try answer()
        try await server(team).unshare(team: team, project: project, from: other)
    }
    func members(team: UUID) async throws -> [OrganizationMember] { try await server(team).members(team: team) }
    func changes(team: UUID, after: Int) async throws -> TeamChanges { try await server(team).changes(team: team, after: after) }
    func createTask(team: UUID, id: UUID, fields: [String: Any]) async throws -> TeamTask {
        try await server(team).createTask(team: team, id: id, fields: fields)
    }
    func updateTask(team: UUID, id: UUID, fields: [String: Any]) async throws -> TeamTask {
        try await server(team).updateTask(team: team, id: id, fields: fields)
    }
    func deleteTask(team: UUID, id: UUID) async throws { try await server(team).deleteTask(team: team, id: id) }
    func trash(team: UUID) async throws -> TeamTrash { try await server(team).trash(team: team) }
    func eraseTask(team: UUID, id: UUID) async throws {
        try answer()
        try await server(team).eraseTask(team: team, id: id)
    }
    func restoreTask(team: UUID, id: UUID) async throws -> TeamTask {
        try answer()
        return try await server(team).restoreTask(team: team, id: id)
    }
    func linkPullRequest(team: UUID, task: UUID, url: String) async throws -> TeamTask {
        try await server(team).linkPullRequest(team: team, task: task, url: url)
    }
    func unlinkPullRequest(team: UUID, task: UUID, _ pullRequest: TaskPullRequest) async throws {
        try await server(team).unlinkPullRequest(team: team, task: task, pullRequest)
    }
    private var notes: [UUID: FakeNoteServer] = [:]
    func noteServer(_ team: UUID) throws -> FakeNoteServer {
        try check()
        if notes[team] == nil { notes[team] = FakeNoteServer() }
        return notes[team]!
    }
    func noteChanges(team: UUID, after: Int) async throws -> TeamNoteChanges { try await noteServer(team).noteChanges(team: team, after: after) }
    func createNote(team: UUID, operation: UUID, fields: [String: Any]) async throws -> SavedTeamNote {
        try await noteServer(team).createNote(team: team, operation: operation, fields: fields)
    }
    func updateNote(team: UUID, id: UUID, operation: UUID, fields: [String: Any]) async throws -> SavedTeamNote {
        try await noteServer(team).updateNote(team: team, id: id, operation: operation, fields: fields)
    }
    func deleteNote(team: UUID, id: UUID) async throws { try await noteServer(team).deleteNote(team: team, id: id) }
    let commentServer = FakeCommentServer(), me = UUID()
    private func commentAPI() throws -> FakeCommentAPI { try check(); return FakeCommentAPI(commentServer, me: me) }
    func comments(team: UUID, task: UUID, after: UUID?) async throws -> TaskCommentPage { try await commentAPI().comments(team: team, task: task, after: after) }
    func addComment(team: UUID, task: UUID, id: UUID, operation: UUID, parent: UUID?, body: String) async throws -> TaskComment {
        try await commentAPI().addComment(team: team, task: task, id: id, operation: operation, parent: parent, body: body)
    }
    func editComment(team: UUID, id: UUID, body: String) async throws -> TaskComment { try await commentAPI().editComment(team: team, id: id, body: body) }
    func resolveComment(team: UUID, id: UUID, _ resolved: Bool) async throws -> TaskComment {
        try await commentAPI().resolveComment(team: team, id: id, resolved)
    }
    func deleteComment(team: UUID, id: UUID) async throws { try await commentAPI().deleteComment(team: team, id: id) }
    let inbox = FakeInbox()
    func notifications(before: Int?) async throws -> NotificationPage { try check(); return try await inbox.notifications(before: before) }
    func markNotification(_ id: Int, read: Bool) async throws { try check(); try await inbox.markNotification(id, read: read) }
    func markNotificationsRead(upTo: Int) async throws { try check(); try await inbox.markNotificationsRead(upTo: upTo) }
    func follows(team: UUID, task: UUID) async throws -> Bool { try check(); return try await inbox.follows(team: team, task: task) }
    func follow(_ on: Bool, team: UUID, task: UUID) async throws -> Bool { try check(); return try await inbox.follow(on, team: team, task: task) }
    /// Newest first, as the server sends it.
    var histories: [UUID: String] = [:]
    func history(team: UUID, task: UUID, before: Int?) async throws -> TaskHistory {
        try answer()
        guard let sample = histories[task] else { throw WorkspaceError(status: 404, message: "This was deleted by someone in your team.") }
        let all = try TeamChanges.decoder.decode(TaskHistory.self, from: Data(sample.utf8)).entries.filter { $0.seq < before ?? .max }
        return TaskHistory(entries: Array(all.prefix(50)), hasMore: all.count > 50)
    }
    private var connected: [UUID: [TeamRepository]] = [:]
    func repositories(team: UUID) async throws -> [TeamRepository] { _ = try server(team); return connected[team] ?? [] }
    func connect(team: UUID, repository: Int) async throws -> [TeamRepository] {
        guard let found = accounts.flatMap(\.repositories).first(where: { $0.id == repository }) else {
            throw WorkspaceError(status: 404, message: "This repository isn’t shared with Foglio on GitHub.")
        }
        connected[team, default: []].append(TeamRepository(id: found.id, name: found.name))
        return connected[team]!
    }
    var accounts: [GitHubAccount] = []
    var link = "https://github.com/apps/foglio/installations/new?state=x"
    var gitHubDown = false, gitHubAvailable = true
    func gitHub(organization: UUID) async throws -> GitHubConnection {
        if offline { throw URLError(.cannotConnectToHost) }
        return GitHubConnection(available: gitHubAvailable, accounts: accounts)
    }
    func refreshGitHub(organization: UUID) async throws -> GitHubConnection {
        if gitHubDown { throw WorkspaceError(status: 502, message: "GitHub is down") }
        return try await gitHub(organization: organization)
    }
    func startGitHub(organization: UUID) async throws -> URL { URL(string: link)! }
    func disconnectGitHub(organization: UUID, account: Int) async throws { accounts.removeAll { $0.id == account } }
    func disconnect(team: UUID, repository: Int) async throws { connected[team]?.removeAll { $0.id == repository } }
}

@MainActor
func workspaceTests() async {
    Check.suite("Workspace selection, local storage and membership") {}
    let suite = "FoglioWorkspaces-\(UUID())"
    let defaults = UserDefaults(suiteName: suite)!
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
    let personal = Store(root: root)
    personal.load()
    let state = AppState(defaults: defaults)
    let api = FixtureWorkspaceAPI()
    var opened: [URL] = []
    let session = WorkspaceSession(state: state, personal: personal, defaults: defaults, api: api, openPage: { opened.append($0) })
    await session.start()
    Check.expect(session.onboarding && !session.canCapture, "the first launch asks where to work before enabling capture")
    session.usePersonal()
    Check.expect(session.canCapture && api.calls == 0, "Personal works without reaching the API")
    state.openQuickNote(in: personal)
    let quick = state.quickNoteId
    personal.updateNoteBody(id: quick, body: "Personal draft")
    state.search = "private"
    state.selectingNotes = true
    state.noteSelection.insert(quick)
    await session.perform(.create(organization: "North Studio", team: "Platform", key: "PLAT"))
    Check.expect(session.activeTeam == api.first && session.connection == .connected, "creation opens the team's library")
    Check.expect(session.activeOrganization?.canManage == true, "an owner can manage the organization")
    Check.expect(state.activeNoteId == nil && state.noteSelection.isEmpty && state.search.isEmpty && state.folderFilter == nil,
                 "workspace changes reset filters and selections")
    Check.expect(session.store.notes.isEmpty && session.store.tasks.isEmpty, "a new team starts empty")
    let savedPersonal = Store(root: root)
    savedPersonal.load()
    Check.equal(savedPersonal.note(id: quick)?.body, "Personal draft", "switching flushes pending personal edits")
    state.openQuickNote(in: session.store)
    var teamQuick = state.quickNoteId
    Check.expect(quick != teamQuick, "each workspace owns its quick note")
    session.store.updateNoteBody(id: teamQuick, body: "Team draft")
    session.store.addTask(TaskItem(label: "Send brief"))
    Check.equal(session.store.tasks.first?.ticketID, "PLAT-?", "a new team task has no number yet")
    await session.syncTasks()
    Check.expect(session.store.tasks.first?.ticketID == "PLAT-1" && session.syncProblem == nil, "the server gives it one")
    let noteServer = try! api.noteServer(api.first.id)
    Check.equal(noteServer.bodies, ["Team draft"], "a team note is shared, and nothing from Personal is")
    noteServer.erase(teamQuick)
    session.store.updateNoteBody(id: teamQuick, body: "Team draft 2")
    state.activeNoteId = teamQuick
    await session.syncTasks()
    let kept = state.quickNoteId
    Check.expect(kept != teamQuick && state.activeNoteId == kept && session.store.note(id: kept)?.body == "Team draft 2" && session.noteConflict?.noteID == kept,
                 "a note that comes back under a new ID stays open and stays the quick note")
    session.openNoteConflict()
    Check.expect(session.noteConflict == nil && state.section == .notes && state.activeNoteId == kept, "the sidebar opens the version that was kept")
    session.store.updateNoteBody(id: kept, body: "Team draft")
    teamQuick = kept
    let discussed = session.store.tasks[0].id, ben = UUID()
    session.comments!.opened(discussed)
    _ = api.commentServer.add("Any news?", by: ben, on: discussed)
    await session.syncTasks()
    Check.equal(session.comments!.threads(on: discussed)?.map(\.first.body), ["Any news?"], "an open task shows a teammate's comment after the next sync")
    session.comments!.type("Tomorrow", at: .new(task: discussed), on: discussed)
    await session.loadRepositories()
    Check.equal(session.repositories, [], "a new team has no repositories")
    let account = GitHubAccount(id: 70, name: "studio", suspended: false, settingsUrl: "https://github.com/settings/installations/70",
                                repositories: [SharedRepository(id: 7, name: "studio/app", isPrivate: true)])
    api.link = "https://example.com/apps/foglio"
    let untrusted = await session.connectGitHub()
    Check.expect(untrusted != nil && opened.isEmpty && !session.waitingForGitHub, "only a GitHub page opens")
    api.link = "https://github.com/apps/foglio/installations/new?state=x"
    let started = await session.connectGitHub()
    Check.expect(started == nil && opened.map(\.absoluteString) == [api.link] && session.waitingForGitHub, "connecting opens GitHub in the browser")
    let waiting = Task { await session.waitForGitHub(every: .milliseconds(5)) }
    try? await Task.sleep(for: .milliseconds(40))
    Check.expect(session.waitingForGitHub, "Foglio waits while the person is in the browser")
    api.accounts = [account]
    await waiting.value
    Check.expect(!session.waitingForGitHub && session.github?.accounts == [account], "the account appears without going back to refresh")
    let refused = await session.show(true, repository: 9), accepted = await session.show(true, repository: 7)
    Check.expect(refused != nil && accepted == nil && session.shows(7) && !session.shows(9), "turning on a repository reports a problem or shows it")
    api.gitHubDown = true
    let down = await session.loadGitHub()
    Check.expect(down == "GitHub is down" && session.github?.accounts == [account] && session.shows(7), "an outage keeps the last known list")
    api.gitHubDown = false
    let off = await session.show(false, repository: 7)
    Check.expect(off == nil && !session.shows(7), "a repository can be turned off")
    _ = await session.show(true, repository: 7)
    let missing = await session.linkPullRequest("https://github.com/studio/app/pull/1", to: session.store.tasks[0].id)
    Check.expect(missing != nil, "a pull request that cannot be linked says why")
    session.store.pullRequests = [session.store.tasks[0].id: []]
    let firstRoot = session.store.root
    await session.perform(.addTeam(organization: api.organizations[0].id, team: "Design", key: "DSN"))
    Check.expect(session.activeTeam == api.second && session.store.tasks.isEmpty && session.store.root != firstRoot,
                 "teams in the same organization have separate stores")
    Check.expect(session.repositories == nil && session.github == nil && session.store.pullRequests.isEmpty, "another team never shows this team's repositories or pull requests")
    Check.expect(session.comments!.drafts.isEmpty && session.comments!.threads(on: discussed) == nil, "another team never shows this team's comments")
    await session.perform(.join(code: "bad"))
    Check.expect(session.message == "Invalid invite" && session.activeTeam == api.second, "a rejected invite leaves the current workspace intact")
    await session.perform(.join(code: "fixture"))
    Check.expect(session.activeTeam == api.third && session.activeOrganization?.canManage == false,
                 "joining selects the invited team with the role from the API")
    Check.equal(session.organizations.count, 2, "multiple organizations remain available")
    await session.perform(.list, selecting: api.first.id)
    Check.equal(session.store.note(id: teamQuick)?.body, "Team draft", "a pending team draft survives a switch")
    Check.equal(state.quickNoteId, teamQuick, "switching back restores the right quick note")
    Check.equal(session.comments!.text(at: .new(task: discussed)), "Tomorrow", "and a comment that was not posted yet")
    Check.expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("comment-drafts.json").path), "nothing about comments is written to Personal")
    let sample = #"{"available":true,"accounts":[{"id":70,"name":"studio","suspended":false,"settingsUrl":"https://github.com.evil.test/x","repositories":[{"id":7,"name":"studio/app","private":true}]}]}"#
    let decoded = try? JSONDecoder().decode(GitHubConnection.self, from: Data(sample.utf8))
    Check.expect(decoded?.accounts.first?.repositories.first?.isPrivate == true && decoded?.accounts.first?.settingsPage == nil, "the server's GitHub answer is read, and only GitHub pages open")
    Check.expect(personal.note(id: teamQuick) == nil && personal.tasks.isEmpty, "the personal connector store has no team items")
    let relaunched = WorkspaceSession(state: AppState(defaults: defaults), personal: personal, defaults: defaults, api: api)
    Check.expect(relaunched.restoring && !relaunched.canCapture, "relaunch checks access before opening the saved workspace")
    await relaunched.start()
    Check.expect(relaunched.activeTeam == api.first && relaunched.store.tasks.first?.ticketID == "PLAT-1", "relaunch restores a verified team and ticket ID")
    api.offline = true
    await relaunched.syncTasks()
    Check.expect(relaunched.syncProblem != nil && relaunched.connection == .offline, "the sidebar says when team tasks cannot be sent")
    await relaunched.refresh()
    Check.expect(relaunched.connection == .offline && relaunched.activeTeam == api.first, "a network failure marks the active session offline")
    let retry = WorkspaceSession(state: AppState(defaults: defaults), personal: personal, defaults: defaults, api: api)
    await retry.start()
    Check.expect(retry.onboarding && retry.activeTeam == nil && !retry.restoring, "an offline launch offers Personal without exposing a saved team")
    api.offline = false
    await retry.start()
    Check.expect(retry.activeTeam == api.first && !retry.onboarding, "retry restores a verified workspace")
    api.organizations.removeFirst()
    await retry.refresh()
    Check.expect(retry.activeTeam == nil && retry.store === personal && retry.state.quickNoteId == quick,
                 "loss of membership returns to the personal library")
    await retry.perform(.list, selecting: api.first.id)
    Check.expect(retry.activeTeam == nil, "a stale team menu entry cannot reopen a revoked workspace")
    let after = WorkspaceSession(state: AppState(defaults: defaults), personal: personal, defaults: defaults, api: api)
    Check.expect(!after.onboarding && !after.restoring, "a completed first run is remembered")
    await checkDisposableAPIIfRequested()
}

/// Exercise the native HTTP client against a separately provisioned test stack.
/// Never use the normal development server, app Keychain or personal library.
private func checkDisposableAPIIfRequested() async {
    guard let value = ProcessInfo.processInfo.environment["FOGLIO_TEST_API_PORT"] else { return }
    guard let port = UInt16(value), port > 0, port != 8788 else {
        Check.expect(false, "FOGLIO_TEST_API_PORT must name an isolated test server")
        return
    }
    func device() -> LocalWorkspaceAPI {
        let token = (UUID().uuidString + UUID().uuidString).replacingOccurrences(of: "-", with: "")
        return LocalWorkspaceAPI(testPort: port, credential: token)
    }
    let owner = device(), guest = device()
    do {
        let created = try await owner.memberships(.create(organization: "Test Studio", team: "Platform", key: "PLAT"))
        guard let organization = created.organizations.first else {
            Check.expect(false, "the API returned no organization")
            return
        }
        let added = try await owner.memberships(.addTeam(organization: organization.id, team: "Design", key: "DSN"))
        guard let id = added.selectedTeamId else {
            Check.expect(false, "the API returned no team")
            return
        }
        let unnamed = try await owner.memberships(.addTeam(organization: organization.id, team: "Platform", key: ""))
        Check.expect(unnamed.organizations.first?.teams.contains { $0.id == unnamed.selectedTeamId && $0.ticketKey == "PLAT2" } == true,
                     "a blank team ID gets a free one from the server")
        let code = try await owner.invite(team: id)
        let joined = try await guest.memberships(.join(code: code))
        Check.expect(joined.selectedTeamId == id && joined.organizations.first?.role == "member", "the native client joins as a member")
        let listed = try await guest.memberships(.list)
        Check.expect(listed.organizations.first?.teams.map(\.id) == [id], "the server returns just the invited team")
        do {
            _ = try await guest.memberships(.join(code: code))
            Check.expect(false, "invite codes cannot be used twice")
        } catch let error as WorkspaceError {
            Check.expect(error.inputRejected, "the client recognizes an invalid invite response")
        }
        await syncScenarios("Go server", team: added.organizations[0].teams.first { $0.id == id }!, first: owner, second: guest)
        await statusScenarios("Go server", team: added.organizations[0].teams.first { $0.id == id }!, owner: owner, member: guest)
        await linkScenarios("Go server", team: added.organizations[0].teams.first { $0.id == id }!, first: owner, second: guest)
        await planScenarios("Go server", team: added.organizations[0].teams.first { $0.id == id }!, other: added.organizations[0].teams.first { $0.ticketKey == "PLAT" }!, owner: owner, member: guest)
        await cycleScenarios("Go server", team: added.organizations[0].teams.first { $0.id == id }!, owner: owner, member: guest)
        await trashScenarios("Go server", team: added.organizations[0].teams.first { $0.id == id }!, first: owner, second: guest)
        await noteScenarios("Go server", team: added.organizations[0].teams.first { $0.id == id }!, first: owner, second: guest)
        let discussed = UUID()
        _ = try await owner.createTask(team: id, id: discussed, fields: ["title": "Discussed", "statusId": "todo", "rank": "zz"])
        await commentScenarios("Go server", team: id, task: discussed, first: FakeCommentAPI(owner), second: FakeCommentAPI(guest))
        try await inboxScenario(team: added.organizations[0].teams.first { $0.id == id }!, owner: owner, guest: guest)
        await checkPullRequests(port: port, owner: owner, guest: guest, team: added.organizations[0].teams.first { $0.id == id }!)
        try await checkMembers(organization: organization.id, owner: owner, guest: guest)
        try await checkLeaving(organization: added.organizations[0], team: id, owner: owner, guest: guest)
    } catch { Check.expect(false, "native client integration failed — \(error.localizedDescription)") }
}

private func checkMembers(organization: UUID, owner: LocalWorkspaceAPI, guest: LocalWorkspaceAPI) async throws {
    func refused(_ message: String, _ change: () async throws -> Void) async {
        do { try await change(); Check.expect(false, message) } catch { Check.equal((error as? WorkspaceError)?.status, 403, message) }
    }
    let list = try await owner.members(organization: organization)
    guard list.count == 2, let me = list.first(where: \.isCurrentUser), let person = list.first(where: { !$0.isCurrentUser }) else {
        Check.expect(false, "the server lists the owner and the guest")
        return
    }
    Check.expect(me.role == "owner" && person.role == "member" && abs(me.joinedAt.timeIntervalSinceNow) < 600, "the client reads roles and join dates")
    await refused("a member cannot remove the owner") { try await guest.removeMember(organization: organization, member: me.id) }
    await refused("nobody can change their own role") { try await owner.changeRole(organization: organization, member: me.id, to: "member") }
    try await owner.changeRole(organization: organization, member: person.id, to: "admin")
    let role = try await guest.memberships(.list).organizations.first?.role
    Check.equal(role, "admin", "the person gets the new role")
    try await owner.removeMember(organization: organization, member: person.id)
    let left = try await guest.memberships(.list).organizations, remaining = try await owner.members(organization: organization)
    Check.expect(left.isEmpty && remaining.map(\.id) == [me.id], "a removed person loses the organization")
    await refused("and can no longer see who is in it") { _ = try await guest.members(organization: organization) }
}

/// The guest was removed, so they come back with a new code first.
private func checkLeaving(organization: Organization, team: UUID, owner: LocalWorkspaceAPI, guest: LocalWorkspaceAPI) async throws {
    func refused(_ status: Int, _ message: String, _ change: () async throws -> Void) async {
        do { try await change(); Check.expect(false, message) } catch { Check.equal((error as? WorkspaceError)?.status, status, message) }
    }
    _ = try await guest.memberships(.join(code: try await owner.invite(team: team)))
    guard let other = organization.teams.first(where: { $0.id != team }),
          let person = try await owner.members(organization: organization.id).first(where: { !$0.isCurrentUser }) else {
        Check.expect(false, "the organization has another team and a guest")
        return
    }
    let renamed = try await owner.memberships(.renameTeam(team, name: "Studio Design"))
    Check.expect(renamed.organizations.first?.teams.contains { $0.id == team && $0.name == "Studio Design" && $0.ticketKey == "DSN" } == true,
                 "the client renames a team, and its ticket key stays")
    await refused(403, "a member cannot rename the organization") { _ = try await guest.memberships(.renameOrganization(organization.id, name: "Mine")) }
    let works = try await owner.memberships(.renameOrganization(organization.id, name: "Test Works"))
    Check.equal(works.organizations.first?.name, "Test Works", "the client renames an organization")
    try await owner.addMember(team: other.id, member: person.id)
    let both = try await guest.memberships(.list).organizations.first?.teams.count
    Check.equal(both, 2, "someone added to a team can open it")
    try await owner.removeMember(team: other.id, member: person.id)
    let one = try await guest.memberships(.list).organizations.first?.teams.map(\.id)
    Check.equal(one, [team], "and no longer once they are taken off it")
    try await owner.addMember(team: other.id, member: person.id)
    let left = try await guest.memberships(.leaveTeam(other.id))
    Check.expect(left.organizations.first?.teams.map(\.id) == [team], "the client leaves one team and keeps the other")
    await refused(409, "the owner cannot leave the organization") { _ = try await owner.memberships(.leaveOrganization(organization.id)) }
    try await owner.changeRole(organization: organization.id, member: person.id, to: "owner")
    let roles = try await owner.memberships(.list).organizations.first?.role
    Check.equal(roles, "admin", "the owner hands the organization over and becomes an admin")
    let gone = try await owner.memberships(.leaveOrganization(organization.id))
    Check.expect(gone.organizations.isEmpty, "and can then leave it")
}

/// Signs events the way GitHub does. The test server must use this secret, and its
/// database needs `github-fixture.sql`, which stands in for the browser.
private func checkPullRequests(port: UInt16, owner: LocalWorkspaceAPI, guest: LocalWorkspaceAPI, team: WorkspaceTeam) async {
    guard let secret = ProcessInfo.processInfo.environment["FOGLIO_TEST_WEBHOOK_SECRET"] else { return }
    var second = 0
    func send(_ number: Int, _ title: String, _ state: String, _ review: String) async {
        second += 1
        let time = "2026-01-01T10:00:\(String(format: "%02d", second))Z"
        var event: [String: Any] = ["action": "submitted", "repository": ["id": 7, "full_name": "studio/app"], "pull_request": [
            "number": number, "title": title, "html_url": "https://github.com/studio/app/pull/\(number)", "state": state, "draft": false,
            "updated_at": time, "head": ["ref": "work"]] as [String: Any]]
        if review != "none" { event["review"] = ["id": second, "state": review, "submitted_at": time, "user": ["id": 1]] as [String: Any] }
        let body = try! JSONSerialization.data(withJSONObject: event)
        let code = HMAC<SHA256>.authenticationCode(for: body, using: SymmetricKey(data: Data(secret.utf8)))
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/v1/webhooks/github")!)
        request.httpMethod = "POST"; request.httpBody = body
        for (name, value) in ["Content-Type": "application/json", "X-GitHub-Event": review == "none" ? "pull_request" : "pull_request_review",
                              "X-GitHub-Delivery": UUID().uuidString, "X-Hub-Signature-256": "sha256=" + code.map { String(format: "%02x", $0) }.joined()] {
            request.setValue(value, forHTTPHeaderField: name)
        }
        let response = try? await URLSession.shared.data(for: request).1 as? HTTPURLResponse
        Check.expect(response?.statusCode == 204, "the server accepts a signed event")
    }
    do {
        let organization = try await owner.memberships(.list).organizations[0].id
        let gitHub = try await guest.gitHub(organization: organization)
        Check.equal(gitHub, GitHubConnection(available: false, accounts: []), "the client reads a server without a GitHub App")
        await send(1, "Setup", "open", "none")
        let connected = try await owner.connect(team: team.id, repository: 7)
        let seen = try await guest.repositories(team: team.id)
        Check.expect(connected == seen && seen.map(\.name) == ["studio/app"], "a member sees the repository an owner connected")
        do {
            _ = try await guest.connect(team: team.id, repository: 7)
            Check.expect(false, "a member cannot connect a repository")
        } catch let error as WorkspaceError { Check.equal(error.status, 403, "a member cannot connect a repository") }
    } catch { Check.expect(false, "connecting a repository failed — \(error.localizedDescription)") }
    await pullRequestScenarios("Go server", team: team, first: owner, second: guest) { task, number, state, review in
        await send(number, "\(task.ticketID) search", state, review)
    }
    do {
        try await owner.disconnect(team: team.id, repository: 7)
        let left = try await owner.repositories(team: team.id)
        Check.expect(left.isEmpty, "a repository can be disconnected")
    } catch { Check.expect(false, "disconnecting failed — \(error.localizedDescription)") }
}
#endif
