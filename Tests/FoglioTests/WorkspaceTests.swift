#if FOGLIO_DEV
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

    func memberships(_ action: WorkspaceAction) async throws -> Memberships {
        calls += 1
        if offline { throw URLError(.cannotConnectToHost) }
        let id: UUID?
        switch action {
        case .list: id = nil
        case .create: id = first.id
        case .addTeam: id = second.id
        case .join(let code):
            guard code == "fixture" else { throw WorkspaceError(message: "Invalid invite") }
            id = third.id
        }
        return Memberships(organizations: organizations, selectedTeamId: id)
    }

    func invite(team: UUID) async throws -> String { "fixture" }

    private var servers: [UUID: FakeTeamServer] = [:]
    private func server(_ team: UUID) throws -> FakeTeamServer {
        if offline { throw URLError(.cannotConnectToHost) }
        if servers[team] == nil { servers[team] = FakeTeamServer() }
        return servers[team]!
    }
    func changes(team: UUID, after: Int) async throws -> TeamChanges { try await server(team).changes(team: team, after: after) }
    func createTask(team: UUID, id: UUID, fields: [String: Any]) async throws -> TeamTask {
        try await server(team).createTask(team: team, id: id, fields: fields)
    }
    func updateTask(team: UUID, id: UUID, fields: [String: Any]) async throws -> TeamTask {
        try await server(team).updateTask(team: team, id: id, fields: fields)
    }
    func deleteTask(team: UUID, id: UUID) async throws { try await server(team).deleteTask(team: team, id: id) }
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
    let session = WorkspaceSession(state: state, personal: personal, defaults: defaults, api: api)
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
    let teamQuick = state.quickNoteId
    Check.expect(quick != teamQuick, "each workspace owns its quick note")
    session.store.updateNoteBody(id: teamQuick, body: "Team draft")
    session.store.addTask(TaskItem(label: "Send brief"))
    Check.equal(session.store.tasks.first?.ticketID, "PLAT-?", "a new team task has no number yet")
    await session.syncTasks()
    Check.expect(session.store.tasks.first?.ticketID == "PLAT-1" && session.syncProblem == nil, "the server gives it one")
    let firstRoot = session.store.root
    await session.perform(.addTeam(organization: api.organizations[0].id, team: "Design", key: "DSN"))
    Check.expect(session.activeTeam == api.second && session.store.tasks.isEmpty && session.store.root != firstRoot,
                 "teams in the same organization have separate stores")
    await session.perform(.join(code: "bad"))
    Check.expect(session.message == "Invalid invite" && session.activeTeam == api.second, "a rejected invite leaves the current workspace intact")
    await session.perform(.join(code: "fixture"))
    Check.expect(session.activeTeam == api.third && session.activeOrganization?.canManage == false,
                 "joining selects the invited team with the role from the API")
    Check.equal(session.organizations.count, 2, "multiple organizations remain available")
    await session.perform(.list, selecting: api.first.id)
    Check.equal(session.store.note(id: teamQuick)?.body, "Team draft", "a pending team draft survives a switch")
    Check.equal(state.quickNoteId, teamQuick, "switching back restores the right quick note")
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
    } catch { Check.expect(false, "native client integration failed — \(error.localizedDescription)") }
}
#endif
