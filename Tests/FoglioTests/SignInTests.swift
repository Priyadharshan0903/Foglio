#if FOGLIO_DEV
import Foundation
@testable import FoglioCore

final class FixtureSignIn: SignInService {
    static let maya = Account(name: "Maya Collins", email: "maya@example.com")
    var saved: Account?
    var result: Result<Account, Error> = .success(maya)
    var signIns = 0, signOuts = 0
    /// The browser is still open. A held call ignores cancellation, like a late answer.
    var held = false
    /// The browser is still open, and the call ends when it is cancelled.
    var pending = false
    init(saved: Account? = nil) { self.saved = saved }

    func signIn() async throws -> Account {
        signIns += 1
        let answer = result
        while held { try? await Task.sleep(for: .milliseconds(2)); await Task.yield() }
        if pending { try await Task.sleep(for: .seconds(60)) }
        return try answer.get()
    }
    func signOut() { signOuts += 1; saved = nil }
}

@MainActor
func signInTests() async {
    Check.suite("Signing in, sessions that end and working without an account") {}
    let suite = "FoglioSignIn-\(UUID())"
    let defaults = UserDefaults(suiteName: suite)!
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
    let personal = Store(root: root); personal.load()
    let api = FixtureWorkspaceAPI(), service = FixtureSignIn()
    func launch(_ service: FixtureSignIn) -> WorkspaceSession {
        WorkspaceSession(state: AppState(defaults: defaults), personal: personal, defaults: defaults, api: api, signIn: SignIn(service: service))
    }
    func until(_ done: () -> Bool) async { for _ in 0..<400 where !done() { try? await Task.sleep(for: .milliseconds(5)) } }
    let session = launch(service), signIn = session.signIn!

    await session.start()
    Check.expect(session.onboarding && session.needsSignIn && api.calls == 0, "the first launch asks nothing of the server")
    session.usePersonal()
    Check.expect(!session.onboarding && session.canCapture && service.signIns == 0, "Personal needs no account")
    await session.refresh()
    Check.expect(api.calls == 0, "nothing is requested for someone who is signed out")
    session.showSignIn()
    Check.expect(session.onboarding, "someone in Personal can still sign in later")

    for (error, expected) in [(SignIn.Problem.cancelled as Error, SignIn.Problem.cancelled), (URLError(.notConnectedToInternet), .offline),
                              (SignIn.Problem.unavailable, .unavailable), (CocoaError(.coderInvalidValue), .unavailable)] {
        service.result = .failure(error)
        await session.startSignIn()
        Check.expect(signIn.problem == expected && !signIn.waiting && signIn.account == nil && api.calls == 0, "a failed sign-in says why: \(expected)")
    }

    service.result = .success(FixtureSignIn.maya)
    service.held = true
    let abandoned = Task { await session.startSignIn() }
    await until { signIn.waiting && service.signIns == 5 }
    Check.expect(signIn.waiting && signIn.problem == nil, "Foglio waits while the browser is open, without the old problem")
    signIn.cancel()
    Check.expect(!signIn.waiting && signIn.problem == nil, "cancelling in Foglio goes back without a warning")
    service.held = false
    await abandoned.value
    Check.expect(signIn.account == nil && api.calls == 0, "an answer that arrives after cancelling is ignored")

    service.held = true
    service.result = .success(Account(name: "Old page", email: "old@example.com"))
    let first = Task { await session.startSignIn() }
    await until { service.signIns == 6 }
    service.result = .success(FixtureSignIn.maya)
    let second = Task { await session.startSignIn() }
    await until { service.signIns == 7 }
    service.held = false
    await first.value; await second.value
    Check.expect(signIn.account == FixtureSignIn.maya && api.calls == 1, "opening the browser again replaces the first page")
    Check.expect(session.activeTeam == api.first && !session.onboarding, "someone with a team goes straight to it")

    session.store.addTask(TaskItem(label: "Not sent yet"))
    api.expired = true
    await session.syncTasks()
    Check.expect(session.needsSignIn && signIn.problem == .ended && session.connection == .unknown, "a refused session is ended")
    Check.expect(session.activeTeam == api.first && !session.onboarding && session.store.tasks.count == 1, "the open team and its edits stay")
    session.showSignIn()
    session.closeSignIn()
    Check.expect(!session.onboarding && session.activeTeam == api.first, "the person can go back to the team without signing in")
    await session.perform(.list, selecting: api.second.id)
    Check.expect(session.onboarding && session.activeTeam == api.first, "opening another team asks them to sign in")
    api.expired = false
    await session.startSignIn()
    Check.expect(session.activeTeam == api.first && !session.onboarding && session.store.tasks.count == 1, "signing in returns to the same team")
    await session.syncTasks()
    Check.expect(session.store.tasks.first?.ticketID == "PLAT-1" && session.connection == .connected, "the waiting edit is sent")

    api.offline = true
    await session.syncTasks(); await session.refresh()
    Check.expect(signIn.account == FixtureSignIn.maya && session.activeTeam == api.first && session.connection == .offline, "being offline signs nobody out")
    let relaunched = launch(FixtureSignIn(saved: FixtureSignIn.maya))
    await relaunched.start()
    Check.expect(relaunched.onboarding && !relaunched.needsSignIn && relaunched.message != nil, "an offline launch keeps the account and says what is wrong")
    api.offline = false
    await relaunched.findTeams()
    Check.expect(relaunched.activeTeam == api.first && !relaunched.onboarding, "trying again opens the last team")

    let folder = session.store.root
    session.store.addTask(TaskItem(label: "Sent while signing out"))
    session.showAccount()
    Check.expect(session.state.section == .settings && session.state.requestedSettingsPane == .account, "the workspace menu opens the account page")
    await session.signOut()
    let sent = try? await api.changes(team: api.first.id, after: 0)
    Check.expect(sent?.changes.contains { if case .task(_, let task?) = $0 { task.fields.title == "Sent while signing out" } else { false } } == true, "signing out sends the waiting edits first")
    Check.expect(service.signOuts == 1 && session.needsSignIn && session.onboarding && session.activeTeam == nil && session.organizations.isEmpty,
                 "signing out closes the team")
    Check.expect(session.store === personal && !session.canCapture, "Personal is loaded behind Welcome")
    Check.expect(FileManager.default.fileExists(atPath: folder.path), "team files are kept, because some edits may not be sent")
    let organizations = api.organizations
    api.organizations = []
    await session.startSignIn()
    Check.expect(session.onboarding && session.activeTeam == nil && session.connection == .connected && session.message == nil, "someone without a team can create or join one")
    let waiting = launch(FixtureSignIn(saved: FixtureSignIn.maya))
    await waiting.start()
    Check.expect(!waiting.needsSignIn, "a saved account is still signed in after a relaunch")
    api.organizations = organizations
    await session.perform(.join(code: "fixture"))
    Check.expect(session.activeTeam == api.third && !session.onboarding, "joining opens the team")

    let unsent = session.store
    unsent.addTask(TaskItem(label: "Written offline"))
    api.offline = true
    await session.signOut()
    Check.expect(session.needsSignIn && session.onboarding, "signing out works offline")
    api.offline = false
    await session.startSignIn()
    await session.perform(.list, selecting: api.third.id)
    Check.expect(session.store.tasks.contains { $0.label == "Written offline" }, "an edit that could not be sent is there after signing in again")
    await session.syncTasks()
    Check.expect(session.store.tasks.first { $0.label == "Written offline" }?.ticketID.hasSuffix("?") == false, "and is sent then")

    api.organizations = [organizations[0]]
    api.expired = true
    await session.refresh()
    api.expired = false
    await session.startSignIn()
    Check.expect(session.activeTeam == api.first, "a person who lost the open team gets another of theirs")
    await teamsWithoutAccountTests()
}

@MainActor
private func teamsWithoutAccountTests() async {
    let suite = "FoglioDeviceTeams-\(UUID())"
    let defaults = UserDefaults(suiteName: suite)!
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
    let personal = Store(root: root); personal.load()
    func launch(_ api: FixtureWorkspaceAPI, _ service: FixtureSignIn?) -> WorkspaceSession {
        WorkspaceSession(state: AppState(defaults: defaults), personal: personal, defaults: defaults, api: api, signIn: service.map { SignIn(service: $0) })
    }
    let local = FixtureWorkspaceAPI(), account = FixtureWorkspaceAPI()
    account.organizations = []
    Check.expect(!launch(account, FixtureSignIn()).leavesTeamsBehind, "a new Mac has no teams to mention")

    let device = launch(local, nil)
    await device.perform(.list, selecting: local.first.id)
    device.store.addTask(TaskItem(label: "Made without an account")); device.store.flushPendingSaves()
    let folder = device.store.root
    Check.expect(device.activeTeam == local.first && !device.leavesTeamsBehind, "the device key still works without an account")

    let session = launch(account, FixtureSignIn())
    await session.start()
    Check.expect(session.onboarding && session.leavesTeamsBehind, "someone with such teams is told before signing in")
    await session.startSignIn()
    Check.expect(!session.needsSignIn && session.organizations.isEmpty && !session.leavesTeamsBehind, "their teams are not in the account")
    let kept = Store(root: folder, teamKey: local.first.ticketKey); kept.load()
    Check.expect(kept.tasks.map(\.label) == ["Made without an account"], "their files stay on this Mac")
    await session.signOut()
    Check.expect(!session.leavesTeamsBehind, "it is not repeated after signing out")

    let again = launch(local, nil)
    await again.perform(.list, selecting: local.first.id)
    Check.expect(again.store.tasks.count == 1, "building without an account opens them again")
    Check.expect(launch(account, FixtureSignIn()).leavesTeamsBehind, "and the next sign-in mentions them again")
    defaults.removeObject(forKey: "teamsWithoutAccount")
    Check.expect(launch(account, FixtureSignIn()).leavesTeamsBehind, "teams from before this was recorded count too")
}
#endif
