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
}
#endif
