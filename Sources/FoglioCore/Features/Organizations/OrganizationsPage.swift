#if FOGLIO_DEV
import SwiftUI

struct OrganizationsPage: View {
    let session: WorkspaceSession
    @Environment(\.theme) private var theme
    @State private var form: OrganizationForm.Mode?
    @State private var invite: (team: WorkspaceTeam, code: String)?
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let form {
                SettingsCard(form.title, hint: form.hint, theme: theme) {
                    OrganizationForm(session: session, mode: form) { show(nil) }
                }
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Button("Create organization") { show(.create) }
                            .buttonStyle(OrganizationButton(theme: theme, primary: true)).modifier(SettingsFocus(theme: theme))
                        Button("Join organization") { show(.join) }
                            .buttonStyle(OrganizationButton(theme: theme)).modifier(SettingsFocus(theme: theme))
                    }
                    HStack(spacing: 8) {
                        WorkspaceConnection(session: session)
                        Text("· Local server").font(Theme.font(.label)).foregroundStyle(theme.muted)
                        Button { session.message = nil; Task { await session.refresh() } } label: {
                            GlyphIcon(.rotateCw).frame(width: 24, height: 24).hoverHighlight(theme)
                        }.buttonStyle(.flat).foregroundStyle(theme.accentDeep).modifier(SettingsFocus(theme: theme))
                            .accessibilityLabel("Refresh memberships").help("Refresh memberships").disabled(session.refreshing)
                    }
                    if let message = session.message { WorkspaceNotice(message: message) }
                }
                if session.organizations.isEmpty && session.connection == .connected {
                    SettingsCard("Personal", hint: "You haven’t joined an organization yet.", theme: theme) {
                        Label("Your personal notes, tasks and calendar stay separate from teams.", icon: .lock)
                            .font(Theme.font(.label)).foregroundStyle(theme.muted)
                    }
                }
                ForEach(session.organizations) { organization in
                    organizationCard(organization)
                }
            }
        }.disabled(session.busy).task { await session.refresh() }
    }

    private func show(_ mode: OrganizationForm.Mode?) {
        session.message = nil
        invite = nil
        form = mode
    }

    private func organizationCard(_ org: Organization) -> some View {
        SettingsCard(org.name, hint: "\(org.role.capitalized) · \(org.teams.count) \(org.teams.count == 1 ? "team" : "teams")", theme: theme) {
            ForEach(org.teams) { team in
                Divider().overlay(theme.line)
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(team.name).font(Theme.font(.body, .medium)).foregroundStyle(theme.text)
                        Text(team.ticketKey).font(Theme.code(.caption)).foregroundStyle(theme.muted)
                    }
                    Spacer(minLength: 4)
                    if org.canManage {
                        Button("Invite") {
                            Task {
                                if let code = await session.invite(team: team.id) {
                                    copied = false
                                    invite = (team, code)
                                }
                            }
                        }.buttonStyle(OrganizationButton(theme: theme)).modifier(SettingsFocus(theme: theme))
                            .accessibilityLabel("Invite someone to \(team.name)")
                    }
                    if session.activeTeam == team {
                        Label("Active", icon: .circleCheck)
                            .font(Theme.font(.label, .medium)).foregroundStyle(theme.accentDeep)
                    } else {
                        Button("Switch") { Task { await session.perform(.list, selecting: team.id) } }
                            .buttonStyle(OrganizationButton(theme: theme)).modifier(SettingsFocus(theme: theme))
                            .accessibilityLabel("Switch to \(team.name)")
                    }
                }
                if session.activeTeam == team { TeamRepositories(session: session, canManage: org.canManage) }
                if let invite, invite.team.id == team.id {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Share this single-use code with someone on this local server. It expires in seven days.")
                            .font(Theme.font(.label)).foregroundStyle(theme.muted).fixedSize(horizontal: false, vertical: true)
                        Text(invite.code).font(Theme.code(.label)).textSelection(.enabled).foregroundStyle(theme.text)
                            .padding(10).background(theme.field, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
                        HStack(spacing: 16) {
                            Button(copied ? "Copied" : "Copy code") {
                                NSPasteboard.general.clearContents()
                                copied = NSPasteboard.general.setString(invite.code, forType: .string)
                            }.buttonStyle(OrganizationButton(theme: theme)).modifier(SettingsFocus(theme: theme))
                            Button("Done") { self.invite = nil }.buttonStyle(.flat).foregroundStyle(theme.muted)
                        }
                    }
                }
            }
            if org.canManage {
                Button { show(.team(org)) } label: {
                    Label("Create team", icon: .plus).font(Theme.font(.label, .semibold))
                        .foregroundStyle(theme.accentDeep).padding(.vertical, 5)
                }.buttonStyle(.flat).modifier(SettingsFocus(theme: theme))
                    .accessibilityLabel("Create a team in \(org.name)")
            }
        }
    }
}
#endif
