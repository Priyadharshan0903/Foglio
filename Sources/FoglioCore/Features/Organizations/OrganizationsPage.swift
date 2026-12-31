#if FOGLIO_DEV
import SwiftUI

struct OrganizationsPage: View {
    let session: WorkspaceSession
    @Environment(\.theme) private var theme
    @State private var form: OrganizationForm.Mode?
    @State private var invite: (team: WorkspaceTeam, code: String)?
    @State private var copied = false
    @State private var openMembers: UUID?
    /// Read from the session, so a changed role or lost access is noticed.
    private var membersOf: Organization? { session.organizations.first { $0.id == openMembers } }

    var body: some View {
        VStack(spacing: 28) {
            if let form {
                SettingsCard(form.title, hint: form.hint) {
                    SettingsBlock { OrganizationForm(session: session, mode: form) { show(nil) } }
                }
            } else if let membersOf {
                OrganizationMembers(session: session, organization: membersOf) { openMembers = nil }
            } else {
                SettingsCard("Membership", hint: session.organizations.isEmpty && session.connection == .connected
                             ? "You haven’t joined an organization yet." : nil) {
                    SettingsRow(session.signIn == nil ? "Local server" : "Foglio server", hint: "Keeps your teams. Personal notes, tasks and calendar stay separate.") {
                        HStack(spacing: 4) {
                            WorkspaceConnection(session: session)
                            Button { session.message = nil; Task { await session.refresh(); await session.loadAllMembers() } } label: {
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
        // Not after every refresh, because the window refreshes memberships every 30 seconds.
        .task(id: session.organizations.map(\.id)) { await session.loadAllMembers() }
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
                    }
                }
                if let invite, invite.team.id == team.id { inviteCode(invite.code) }
            }
            SettingsRow("Members", hint: org.canManage ? "Change roles or remove someone." : "See who is in \(org.name).") {
                HStack(spacing: 12) {
                    if let members = session.members(of: org.id) { MemberAvatars(members: members) { showMembers(of: org) } }
                    Button(org.canManage ? "Manage" : "View") { showMembers(of: org) }.buttonStyle(.secondaryAction)
                        .accessibilityLabel("\(org.canManage ? "Manage" : "View") members of \(org.name)")
                }
            }
            if org.canManage {
                SettingsBlock {
                    Button { show(.team(org)) } label: { Label("Create team…", icon: .plus) }.buttonStyle(.secondaryAction)
                        .accessibilityLabel("Create a team in \(org.name)")
                }
            }
        }
    }

    private func showMembers(of org: Organization) {
        session.message = nil
        invite = nil
        openMembers = org.id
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
