#if FOGLIO_DEV
import Foundation
@testable import FoglioCore

@MainActor
func memberTests() async {
    Check.suite("Organization members, roles and removal") {}
    let suite = "FoglioMembers-\(UUID())"
    let defaults = UserDefaults(suiteName: suite)!
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
    let personal = Store(root: root); personal.load()
    let api = FixtureWorkspaceAPI(), service = FixtureSignIn(saved: FixtureSignIn.maya)
    let session = WorkspaceSession(state: AppState(defaults: defaults), personal: personal, defaults: defaults, api: api, signIn: SignIn(service: service))
    func person(_ role: String, you: Bool = false) -> OrganizationMember {
        OrganizationMember(userId: UUID(), role: role, joinedAt: Date(), isCurrentUser: you)
    }

    func allowed(_ reader: String) -> [String] {
        let organization = Organization(id: UUID(), name: "Studio", role: reader, teams: [])
        return ["owner", "admin", "member"].filter { organization.canChange(person($0)) }
            + (organization.canChange(person(reader, you: true)) ? ["self"] : [])
    }
    Check.equal(allowed("owner"), ["admin", "member"], "an owner can change admins and members")
    Check.equal(allowed("admin"), ["member"], "an admin can change only members")
    Check.equal(allowed("member"), [], "a member can change nobody")

    let sample = #"{"userId":"3f2a0000-0000-4000-8000-000000000000","role":"member","joinedAt":"2026-12-24T09:30:00.123456Z","isCurrentUser":false}"#
    let unnamed = try? TeamChanges.decoder.decode(OrganizationMember.self, from: Data(sample.utf8))
    Check.equal(unnamed?.label, "Person 3F2A", "someone without a name gets a short code")

    let me = person("owner", you: true), admin = person("admin"), member = person("member")
    Check.equal(me.label, "You (\(me.code))", "everyone can read out their own code")
    let first = api.organizations[0].id, second = api.organizations[1].id
    api.directory = [first: [me, admin, member], second: [person("owner"), person("member", you: true)]]
    await session.start()
    await session.findTeams()
    Check.expect(session.members(of: first) == nil, "nothing is shown before the server answers")
    let loaded = await session.loadMembers(of: first)
    Check.expect(loaded == nil && session.members(of: first)?.count == 3, "the members load")
    Check.expect(session.members(of: second) == nil, "one organization never shows another's members")

    let promoted = await session.change(member, in: first, to: "admin")
    Check.expect(promoted == nil && session.members(of: first)?.last?.role == "admin", "a new role shows after the change")
    api.refusal = WorkspaceError(status: 409, message: "Membership changed.")
    api.directory[first] = [me, admin]
    let late = await session.change(member, in: first, to: nil)
    Check.expect(late == "Membership changed." && session.members(of: first)?.count == 2, "a refused change says why and shows the current list")
    let removed = await session.change(admin, in: first, to: nil)
    Check.expect(removed == nil && session.members(of: first) == [me], "a removed person leaves the list")

    api.offline = true
    let offline = await session.loadMembers(of: first)
    Check.expect(offline != nil && session.members(of: first) == [me] && !session.needsSignIn, "being offline keeps the last list")
    api.offline = false
    _ = await session.loadMembers(of: second)
    Check.expect(session.members(of: first) == nil && session.members(of: second)?.count == 2, "opening another organization replaces the list")

    api.directory[second] = nil
    api.organizations.remove(at: 1)
    let revoked = await session.loadMembers(of: second)
    Check.expect(revoked != nil && !session.organizations.contains { $0.id == second }, "someone who was removed loses the organization")
    api.expired = true
    let ended = await session.loadMembers(of: first)
    Check.expect(ended == SignIn.Problem.ended.message && session.needsSignIn, "an ended session asks to sign in")
    api.expired = false
    await session.startSignIn()
    _ = await session.loadMembers(of: first)
    await session.signOut()
    Check.expect(session.members(of: first) == nil, "signing out forgets the members")
    await organizationChangeTests()
}

@MainActor
private func organizationChangeTests() async {
    Check.suite("Renaming and leaving organizations and teams") {}
    let suite = "FoglioOrganizationChanges-\(UUID())"
    let defaults = UserDefaults(suiteName: suite)!
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
    let personal = Store(root: root); personal.load()
    let api = FixtureWorkspaceAPI()
    let session = WorkspaceSession(state: AppState(defaults: defaults), personal: personal, defaults: defaults, api: api)
    let studio = api.organizations[0].id, journal = api.organizations[1].id, open = api.first.id
    session.usePersonal()
    await session.perform(.list, selecting: open)

    await session.perform(.renameOrganization(studio, name: "North Works"))
    Check.expect(session.organizations.first?.name == "North Works" && session.activeTeam?.id == open && session.message == nil,
                 "a renamed organization shows its new name and keeps the open team")
    let files = session.store.root
    await session.perform(.renameTeam(open, name: "Core"))
    Check.expect(session.activeTeam?.name == "Core" && session.activeTeam?.ticketKey == "PLAT" && session.store.root == files,
                 "a renamed team stays open, with its ticket key and its files")
    api.refusal = WorkspaceError(status: 403, message: "Only owners and admins can rename.")
    await session.perform(.renameTeam(open, name: "Mine"))
    Check.expect(session.message == "Only owners and admins can rename." && session.activeTeam?.name == "Core", "a refused rename says why and changes nothing")

    let me = OrganizationMember(userId: UUID(), role: "owner", joinedAt: Date(), isCurrentUser: true)
    let ben = OrganizationMember(userId: UUID(), role: "member", joinedAt: Date(), isCurrentUser: false, name: "Ben Ortiz")
    api.directory[studio] = [me, ben]
    try! api.server(open).people = [me]
    let added = await session.put(ben, on: open, true), again = await session.put(ben, on: open, true)
    let onTeam = try? await session.members(on: open).get()
    Check.expect(added == nil && again == nil && onTeam == [me, ben], "someone from the organization is put on a team once")
    api.refusal = WorkspaceError(status: 404, message: "This person is not on this team.")
    let refused = await session.put(ben, on: open, false)
    Check.equal(refused, "This person is not on this team.", "a refused change to a team says why")
    let removed = await session.put(ben, on: open, false)
    let rest = try? await session.members(on: open).get()
    Check.expect(removed == nil && rest == [me], "and taken off it again")

    await session.leave(.leaveTeam(api.second.id))
    Check.expect(session.activeTeam?.id == open && session.organizations.first?.teams.map(\.id) == [open] && session.message == nil,
                 "leaving another team keeps the open one")
    api.offline = true
    await session.leave(.leaveTeam(open))
    Check.expect(session.activeTeam?.id == open && session.message != nil, "nobody leaves a team while the server cannot be reached")
    api.offline = false
    await session.leave(.leaveOrganization(studio))
    Check.expect(session.message == "Make someone else the owner first." && session.activeTeam?.id == open, "the owner is told why they cannot leave")
    _ = await session.loadMembers(of: studio)
    let handed = await session.change(ben, in: studio, to: "owner")
    Check.expect(handed == nil && session.members(of: studio)?.map(\.role) == ["admin", "owner"] && session.organizations.first?.role == "admin",
                 "handing over the organization makes the reader an admin")

    session.store.addTask(TaskItem(label: "Hand over"))
    let waiting = session.store.tasks[0].id
    await session.leave(.leaveTeam(open))
    let sent = (try? await api.changes(team: open, after: 0))?.changes.contains {
        if case .task(let id, _) = $0 { return id == waiting }
        return false
    }
    Check.expect(sent == true, "an edit that was waiting is sent before the person leaves")
    Check.expect(session.activeTeam == nil && session.store === personal && session.message == nil && personal.tasks.isEmpty,
                 "leaving the open team returns to Personal without a warning, and brings nothing along")
    await session.leave(.leaveOrganization(journal))
    Check.expect(session.organizations.map(\.id) == [studio] && session.message == nil, "a member can leave an organization")
    await session.leave(.leaveOrganization(studio))
    Check.expect(session.organizations.isEmpty && session.message == nil, "and so can a former owner")
}
#endif
