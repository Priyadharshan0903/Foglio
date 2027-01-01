#if FOGLIO_DEV
import SwiftUI

struct OrganizationsPage: View {
    let session: WorkspaceSession
    @Environment(\.theme) private var theme
    @State private var form: OrganizationForm.Mode?
    @State private var invite: (team: WorkspaceTeam, code: String)?
    @State private var copied = false
    @State private var openMembers: (organization: UUID, team: UUID?)?
    @State private var leaving: Leaving?
    /// Read from the session, so a changed role or lost access is noticed. A team that is
    /// gone closes its list.
    private var membersOf: (organization: Organization, team: WorkspaceTeam?)? {
        guard let open = openMembers, let organization = session.organizations.first(where: { $0.id == open.organization }) else { return nil }
        guard let id = open.team else { return (organization, nil) }
        guard let team = organization.teams.first(where: { $0.id == id }) else { return nil }
        return (organization, team)
    }
    /// Without an action there is nothing to confirm, only a reason to read.
    private struct Leaving {
        let title: String
        let action: WorkspaceAction?
        let warning: String
    }

    var body: some View {
        VStack(spacing: 28) {
            if let form {
                SettingsCard(form.title, hint: form.hint) {
                    SettingsBlock { OrganizationForm(session: session, mode: form) { show(nil) } }
                }
            } else if let membersOf {
                OrganizationMembers(session: session, organization: membersOf.organization, team: membersOf.team) { openMembers = nil }
            } else {
                SettingsCard("Membership", hint: session.organizations.isEmpty && session.connection == .connected
                             ? "You haven’t joined an organization yet." : nil) {
                    SettingsRow(session.signIn == nil ? "Local server" : "Foglio server", hint: "Keeps your teams. Personal notes, tasks and calendar stay separate.") {
                        HStack(spacing: 4) {
                            WorkspaceConnection(session: session)
                            Button { session.message = nil; Task { await session.refresh() } } label: {
                                GlyphIcon(.rotateCw).foregroundStyle(theme.muted).iconButtonFrame().hoverHighlight(theme, cornerRadius: Theme.Radius.control)
                            }.buttonStyle(.flat).accessibilityLabel("Refresh memberships").help("Refresh memberships").disabled(session.refreshing)
                        }
                    }
                    SettingsRow("Add an organization", hint: "Start your own, or use an invite code.") {
                        HStack(spacing: 8) {
                            Button("Join…") { show(.join) }.buttonStyle(.secondaryAction).accessibilityLabel("Join organization")
                            Button("Create…") { show(.create) }.buttonStyle(.primaryAction).accessibilityLabel("Create organization")
                        }
                    }
                    if let message = session.message { SettingsBlock { NoticeBar(message) } }
                }
                ForEach(session.organizations) { organizationCard($0) }
            }
        }.disabled(session.busy).task { await session.refresh() }
        .alert(leaving?.title ?? "", isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } }), presenting: leaving) { target in
            if let action = target.action {
                Button("Leave", role: .destructive) { Task { await session.leave(action) } }
                Button("Cancel", role: .cancel) {}
            } else {
                Button("OK", role: .cancel) {}
            }
        } message: { target in
            Text(target.warning)
        }
    }

    private func show(_ mode: OrganizationForm.Mode?) {
        session.message = nil
        invite = nil
        form = mode
    }

    private func organizationCard(_ org: Organization) -> some View {
        SettingsCard(org.name, hint: "\(org.role.capitalized) · \(org.teams.count) \(org.teams.count == 1 ? "team" : "teams")") {
            ForEach(org.teams) { team in
                SettingsRow(team.name, hint: "Tasks start with \(team.ticketKey)") {
                    HStack(spacing: 8) {
                        if org.canManage {
                            Button("Invite") { Task { await createInvite(for: team) } }.buttonStyle(.secondaryAction)
                                .accessibilityLabel("Invite someone to \(team.name)")
                        }
                        if session.activeTeam == team {
                            Label("Active", icon: .circleCheck).font(Theme.font(.label, .medium)).foregroundStyle(theme.done)
                                .padding(.horizontal, 6)
                        } else {
                            Button("Switch") { Task { await session.perform(.list, selecting: team.id) } }.buttonStyle(.secondaryAction)
                                .accessibilityLabel("Switch to \(team.name)")
                        }
                        ThemedDropdown(title: "Options for \(team.name)", theme: theme, symbol: .ellipsis, options: options(for: team, in: org))
                    }
                }
                if let invite, invite.team.id == team.id { inviteCode(invite.code) }
            }
            SettingsRow("Members", hint: org.canManage ? "See who is in \(org.name), change roles or remove someone." : "See who is in \(org.name).") {
                Button(org.canManage ? "Manage" : "View") { showMembers(of: org) }.buttonStyle(.secondaryAction)
                    .accessibilityLabel("\(org.canManage ? "Manage" : "View") members of \(org.name)")
            }
            SettingsBlock {
                HStack(spacing: 8) {
                    if org.canManage {
                        Button { show(.team(org)) } label: { Label("Create team…", icon: .plus) }.buttonStyle(.secondaryAction)
                            .accessibilityLabel("Create a team in \(org.name)")
                    }
                    Spacer(minLength: 0)
                    ThemedDropdown(title: "Options for \(org.name)", theme: theme, symbol: .ellipsis, options: options(for: org))
                }
            }
        }
    }

    private func showMembers(of org: Organization, team: WorkspaceTeam? = nil) {
        session.message = nil
        invite = nil
        openMembers = (org.id, team?.id)
    }

    private func options(for team: WorkspaceTeam, in org: Organization) -> [DropdownOption] {
        var list = [DropdownOption("Members…") { showMembers(of: org, team: team) }]
        if org.canManage { list.append(DropdownOption("Rename…") { show(.renameTeam(team)) }) }
        return list + [.divider, DropdownOption("Leave team…") { leaving = leave(team) }]
    }

    private func options(for org: Organization) -> [DropdownOption] {
        var list: [DropdownOption] = []
        if org.canManage { list += [DropdownOption("Rename…") { show(.renameOrganization(org)) }, .divider] }
        return list + [DropdownOption("Leave organization…") { leaving = leave(org) }]
    }

    private func leave(_ team: WorkspaceTeam) -> Leaving {
        Leaving(title: "Leave \(team.name)?", action: .leaveTeam(team.id),
                warning: "You’ll lose access to its tasks and notes. What you created stays with the team, and an owner or admin can add you again.")
    }

    /// The owner has to hand the organization over first, so they are told how.
    private func leave(_ org: Organization) -> Leaving {
        guard org.role != "owner" else {
            return Leaving(title: "You own \(org.name)", action: nil,
                           warning: "Make someone else the owner first. Open Members, then choose Make owner in their role menu. After that you can leave.")
        }
        return Leaving(title: "Leave \(org.name)?", action: .leaveOrganization(org.id),
                       warning: "You’ll lose access to every team in it. What you created stays with the teams. To come back, you need a new invite code.")
    }

    private func createInvite(for team: WorkspaceTeam) async {
        guard let code = await session.invite(team: team.id) else { return }
        copied = false
        invite = (team, code)
    }

    private func inviteCode(_ code: String) -> some View {
        SettingsBlock {
            Text("Share this single-use code with your teammate. It expires in seven days.")
                .font(Theme.font(.label)).foregroundStyle(theme.muted).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Text(code).font(Theme.code(.label)).textSelection(.enabled).foregroundStyle(theme.text).lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading).inputField()
                Button(copied ? "Copied" : "Copy code") {
                    NSPasteboard.general.clearContents()
                    copied = NSPasteboard.general.setString(code, forType: .string)
                }.buttonStyle(.primaryAction)
                Button("Done") { invite = nil }.buttonStyle(.secondaryAction)
            }
        }
    }
}
#endif
