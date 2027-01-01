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

/// The first people to join, and how many more. Not a Tab stop, because the button beside it opens the same list.
struct MemberAvatars: View {
    let members: [OrganizationMember]
    let open: () -> Void
    @Environment(\.theme) private var theme

    var shown: ArraySlice<OrganizationMember> { members.prefix(3) }
    var more: Int { members.count - shown.count }

    var body: some View {
        Button(action: open) {
            HStack(spacing: 4) {
                HStack(spacing: -6) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, member in
                        avatar(member).padding(2).background(theme.card, in: Circle()).zIndex(Double(shown.count - index))
                    }
                }
                if more > 0 { Text("+\(more)").font(Theme.font(.label, .medium)).monospacedDigit().foregroundStyle(theme.text) }
            }.accessibilityHidden(true)
        }
        .buttonStyle(.flat).focusable(false).accessibilityLabel(members.count == 1 ? "1 member" : "\(members.count) members")
    }

    @ViewBuilder private func avatar(_ member: OrganizationMember) -> some View {
        let size = Theme.scaled(22)
        if let name = member.name {
            AssigneeMark(name: name, size: size)
        } else {
            GlyphIcon(.user, .small).foregroundStyle(theme.muted).frame(width: size, height: size).background(theme.selected, in: Circle())
                .help(member.label)
        }
    }
}

/// Everyone in one organization, with what the reader may change about them.
struct OrganizationMembers: View {
    let session: WorkspaceSession
    let organization: Organization
    let close: () -> Void
    @State private var error: String?
    @State private var changing: UUID?
    @State private var removing: OrganizationMember?
    @Environment(\.theme) private var theme

    private var members: [OrganizationMember]? { session.members(of: organization.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Button(action: close) { Label("All organizations", icon: .chevronLeft) }.buttonStyle(.secondaryAction)
                .keyboardShortcut(.cancelAction)
            SettingsCard("Members of \(organization.name)", hint: hint) {
                if let error {
                    SettingsBlock { NoticeBar(error) { Button("Try again") { Task { await load() } }.disabled(changing != nil) } }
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
        .task(id: organization.id) { await load() }
        .alert("Remove \(removing?.label ?? "") from \(organization.name)?",
               isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { member in
            Button("Remove", role: .destructive) { change(member, to: nil) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("They lose access to every team in this organization. Tasks they worked on stay, and you can invite them again.")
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
            if organization.canChange(member) {
                ThemedDropdown(title: "Role of \(member.label)", theme: theme, value: member.role.capitalized, outlined: true, options: options(member))
                    .fixedSize().disabled(changing != nil)
            } else {
                Text(member.role.capitalized).font(Theme.font(.label, .medium)).foregroundStyle(theme.muted).padding(.horizontal, 11)
            }
        }
    }

    private func options(_ member: OrganizationMember) -> [DropdownOption] {
        ["admin", "member"].map { role in
            DropdownOption(role.capitalized, selected: member.role == role) { if member.role != role { change(member, to: role) } }
        } + [.divider, DropdownOption("Remove…") { removing = member }]
    }

    private func load() async { error = await session.loadMembers(of: organization.id) }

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
