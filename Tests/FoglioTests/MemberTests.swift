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
    Check.expect(session.members(of: first) == [me] && session.members(of: second)?.count == 2, "each organization keeps its own list")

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
    await memberAvatarTests()
}

@MainActor
private func memberAvatarTests() async {
    let suite = "FoglioMemberAvatars-\(UUID())"
    let defaults = UserDefaults(suiteName: suite)!
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
    let personal = Store(root: root); personal.load()
    let api = FixtureWorkspaceAPI(), service = FixtureSignIn(saved: FixtureSignIn.maya)
    let session = WorkspaceSession(state: AppState(defaults: defaults), personal: personal, defaults: defaults, api: api, signIn: SignIn(service: service))
    func people(_ count: Int) -> [OrganizationMember] {
        (0..<count).map { OrganizationMember(userId: UUID(), role: $0 == 0 ? "owner" : "member", joinedAt: Date(), isCurrentUser: $0 == 0) }
    }
    func until(_ done: () -> Bool) async { for _ in 0..<400 where !done() { try? await Task.sleep(for: .milliseconds(5)) } }

    for (count, avatars, more) in [(1, 1, 0), (2, 2, 0), (3, 3, 0), (4, 3, 1), (7, 3, 4)] {
        let list = people(count), row = MemberAvatars(members: list) {}
        Check.expect(row.shown.map(\.id) == list.prefix(avatars).map(\.id) && row.more == more, "\(count) people show the first \(avatars) and +\(more)")
    }

    let first = api.organizations[0].id, second = api.organizations[1].id
    await session.findTeams()
    api.directory = [first: people(4)]
    await session.loadAllMembers()
    Check.expect(session.members(of: first)?.count == 4 && session.members(of: second) == nil, "an organization that fails to load leaves the others alone")
    api.directory[second] = people(2)
    await session.loadAllMembers()
    Check.expect(session.members(of: first) == api.directory[first] && session.members(of: second) == api.directory[second], "every organization shows its own people")
    api.offline = true
    await session.loadAllMembers()
    Check.expect(session.members(of: first)?.count == 4 && session.members(of: second)?.count == 2, "being offline keeps the last people")
    api.offline = false

    let leaving = api.directory[first]![3]
    api.holdsNext = true
    let slow = Task { await session.loadMembers(of: first) }
    await until { api.holding }
    _ = await session.change(leaving, in: first, to: nil)
    Check.expect(session.members(of: first)?.count == 3, "a removed person is no longer counted")
    api.holding = false
    _ = await slow.value
    Check.expect(session.members(of: first)?.contains(leaving) == false, "a slow answer from before that does not bring them back")

    let listed = api.directory[first]!
    api.directory[first] = nil
    api.refusal = WorkspaceError(status: 409, message: "Membership changed.")
    _ = await session.change(listed[2], in: first, to: nil)
    Check.expect(session.members(of: first) == listed, "a refused removal keeps the person when the list cannot load again")
    let unread = await session.change(listed[2], in: first, to: nil)
    Check.expect(unread != nil && session.members(of: first) == Array(listed.prefix(2)), "a removed person is not counted when the list cannot load again")
    api.directory[first] = Array(listed.prefix(2))

    api.holdsNext = true
    let late = Task { await session.loadMembers(of: first) }
    await until { api.holding }
    await session.signOut()
    api.holding = false
    _ = await late.value
    Check.expect(session.members(of: first) == nil && session.members(of: second) == nil, "signing out forgets every list, also one that arrives later")
}
#endif
