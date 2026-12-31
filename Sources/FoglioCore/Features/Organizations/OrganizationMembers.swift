#if FOGLIO_DEV
import SwiftUI

struct OrganizationMember: Decodable, Identifiable, Equatable {
    let userId: UUID
    let role: String
    let joinedAt: Date
    let isCurrentUser: Bool
    /// Missing for a person the server knows only by a device key.
    var name: String?
    var email: String?

    var id: UUID { userId }
    var person: TeamPerson { TeamPerson(id: userId, name: name, email: email, isCurrentUser: isCurrentUser) }
    var code: String { person.code }
    var label: String { person.label }
}

extension Organization {
    /// The server has the same rule and the final say.
    func canChange(_ member: OrganizationMember) -> Bool {
        guard !member.isCurrentUser, member.role != "owner" else { return false }
        return role == "owner" || (role == "admin" && member.role == "member")
    }
}

/// Everyone in one organization or on one of its teams, with what the reader may change
/// about them.
struct OrganizationMembers: View {
    let session: WorkspaceSession
    let organization: Organization
    /// Lists who is on this team instead of everyone in the organization.
    var team: WorkspaceTeam?
    let close: () -> Void
    @State private var error: String?
    @State private var changing: UUID?
    @State private var removing: OrganizationMember?
    @State private var promoting: OrganizationMember?
    @State private var onTeam: [OrganizationMember]?
    @Environment(\.theme) private var theme

    private var members: [OrganizationMember]? { team == nil ? session.members(of: organization.id) : onTeam }
    /// People in the organization whom the reader could put on the team.
    private var candidates: [OrganizationMember] {
        guard organization.canManage, let onTeam, let everyone = session.members(of: organization.id) else { return [] }
        return everyone.filter { person in !onTeam.contains { $0.id == person.id } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Button(action: close) { Label("All organizations", icon: .chevronLeft) }.buttonStyle(.secondaryAction)
                .keyboardShortcut(.cancelAction)
            SettingsCard("Members of \(team?.name ?? organization.name)", hint: hint) {
                if let error {
                    SettingsBlock { NoticeBar(error) { Button("Try again") { Task { await load() } }.disabled(changing != nil) } }
                }
                if let team, !candidates.isEmpty {
                    SettingsBlock {
                        ThemedDropdown(title: "Add someone to \(team.name)", theme: theme, value: "Add someone", symbol: .plus, outlined: true,
                                       options: candidates.map { person in DropdownOption(person.label) { put(person, on: team, true) } })
                            .fixedSize().disabled(changing != nil)
                    }
                }
                if let members {
                    LazyVStack(spacing: 0) { ForEach(members) { member in SettingsBlock { row(member) } } }
                } else if error == nil {
                    SettingsBlock {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Loading members…").font(Theme.font(.body)).foregroundStyle(theme.muted)
                        }.accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .task(id: team?.id ?? organization.id) { await load() }
        .alert("Remove \(removing?.label ?? "") from \(team?.name ?? organization.name)?",
               isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { member in
            Button("Remove", role: .destructive) {
                if let team { put(member, on: team, false) } else { change(member, to: nil) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text(team == nil ? "They lose access to every team in this organization. Tasks they worked on stay, and you can invite them again."
                 : "They stay in \(organization.name) and on their other teams. Tasks they worked on stay, and you can add them again.")
        }
        .alert("Make \(promoting?.label ?? "") the owner of \(organization.name)?",
               isPresented: Binding(get: { promoting != nil }, set: { if !$0 { promoting = nil } }), presenting: promoting) { member in
            Button("Make owner", role: .destructive) { change(member, to: "owner") }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("You’ll become an admin. Only the new owner can make you the owner again.")
        }
    }

    private var hint: String? {
        guard let members else { return nil }
        guard members.contains(where: { $0.name == nil }) else { return nil }
        return members.count == 1 ? "Only you, so far. Go back and choose Invite beside a team to add someone."
            : "Names appear once people sign in with an account. Until then, ask someone for the code beside “You” on their Mac."
    }

    private func row(_ member: OrganizationMember) -> some View {
        HStack(spacing: 14) {
            Group {
                if let name = member.name { Text(name.prefix(1).uppercased()).font(Theme.font(.body, .semibold)) } else { GlyphIcon(.user) }
            }
            .foregroundStyle(theme.text).frame(width: Theme.scaled(34), height: Theme.scaled(34)).background(theme.track, in: Circle())
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(member.label).font(Theme.font(.body, .medium)).foregroundStyle(theme.text)
                    if member.isCurrentUser, member.name != nil { Text("You").font(Theme.font(.label)).foregroundStyle(theme.muted).layoutPriority(1) }
                }
                Text([member.email, "Joined \(member.joinedAt.formatted(date: .abbreviated, time: .omitted))"].compactMap { $0 }.joined(separator: " · "))
                    .font(Theme.font(.label)).foregroundStyle(theme.muted).truncationMode(.middle)
            }.lineLimit(1).help([member.label, member.email].compactMap { $0 }.joined(separator: "\n")).accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            if changing == member.id { ProgressView().controlSize(.small).accessibilityLabel("Changing \(member.label)") }
            if team == nil, organization.canChange(member) {
                ThemedDropdown(title: "Role of \(member.label)", theme: theme, value: member.role.capitalized, outlined: true, options: options(member))
                    .fixedSize().disabled(changing != nil)
            } else {
                Text(member.role.capitalized).font(Theme.font(.label, .medium)).foregroundStyle(theme.muted).padding(.horizontal, 11)
                if let team, organization.canChange(member) {
                    Button("Remove") { removing = member }.buttonStyle(.secondaryAction).disabled(changing != nil)
                        .accessibilityLabel("Remove \(member.label) from \(team.name)")
                }
            }
        }
    }

    /// Only the owner can hand the organization to someone else.
    private func options(_ member: OrganizationMember) -> [DropdownOption] {
        var list = ["admin", "member"].map { role in
            DropdownOption(role.capitalized, selected: member.role == role) { if member.role != role { change(member, to: role) } }
        }
        if organization.role == "owner" { list.append(DropdownOption("Make owner…") { promoting = member }) }
        return list + [.divider, DropdownOption("Remove…") { removing = member }]
    }

    /// A team's list also needs everyone in the organization, to offer who could be added.
    private func load() async {
        error = await session.loadMembers(of: organization.id)
        guard let team else { return }
        switch await session.members(on: team.id) {
        case .success(let list): onTeam = list
        case .failure(let problem): error = problem.message
        }
    }

    private func put(_ member: OrganizationMember, on team: WorkspaceTeam, _ on: Bool) {
        guard changing == nil else { return }
        changing = member.id
        Task {
            let problem = await session.put(member, on: team.id, on)
            await load()
            if let problem { error = problem }
            changing = nil
        }
    }

    private func change(_ member: OrganizationMember, to role: String?) {
        guard changing == nil else { return }
        changing = member.id
        Task {
            error = await session.change(member, in: organization.id, to: role)
            changing = nil
        }
    }
}
#endif
