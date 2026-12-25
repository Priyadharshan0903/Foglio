#if FOGLIO_DEV
import SwiftUI

struct WorkspaceWindow: View {
    let session: WorkspaceSession
    let calendar: CalendarSource
    private var theme: Theme { session.state.theme }

    var body: some View {
        Group {
            if session.restoring {
                ProgressView("Checking team access…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(theme.bg)
            } else if session.onboarding {
                WorkspaceWelcome(session: session)
            } else {
                MainWindowView(state: session.state, store: session.store, calendar: calendar)
                    .id(session.store.root)
                    .environment(session)
            }
        }
        .environment(\.theme, theme)
        .preferredColorScheme(theme.isDark ? .dark : .light)
        .task {
            await session.start()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
                // Never dismiss an in-progress task or calendar edit on refresh.
                if session.needsRefresh && NSApp.isActive && session.state.taskEdit == nil && NSApp.keyWindow?.sheetParent == nil {
                    await session.refresh()
                }
            }
        }
        .task(id: session.activeTeam?.id) {
            guard session.activeTeam != nil else { return }
            while !Task.isCancelled {
                if NSApp.isActive { await session.syncTasks() }
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard !session.restoring, session.needsRefresh, session.state.taskEdit == nil && NSApp.keyWindow?.sheetParent == nil else { return }
            Task { await session.refresh() }
        }
    }
}

struct WorkspaceWelcome: View {
    let session: WorkspaceSession
    @Environment(\.theme) private var theme
    @State private var form: OrganizationForm.Mode?

    var body: some View {
        VStack(spacing: 24) {
            if let form {
                SettingsCard(form.title, hint: form.hint, theme: theme) {
                    OrganizationForm(session: session, mode: form) {
                        session.message = nil
                        self.form = nil
                    }
                }
            } else {
                VStack(spacing: 10) {
                    HStack(spacing: 5) {
                        Rectangle().fill(theme.text).frame(width: 2, height: 32)
                            .overlay { Circle().fill(theme.accent).frame(width: 9, height: 9) }
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach([17, 18, 11], id: \.self) { width in
                                Capsule().fill(theme.text).frame(width: CGFloat(width), height: 2)
                            }
                        }
                    }.frame(width: 58, height: 58).background(theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
                        .overlay { RoundedRectangle(cornerRadius: Theme.Radius.panel).stroke(theme.line) }.accessibilityHidden(true)
                    Text("Welcome to Foglio").font(Theme.font(.display, .semibold)).foregroundStyle(theme.text)
                        .accessibilityAddTraits(.isHeader)
                    Text("Choose where to start. You can switch anytime in the sidebar.")
                        .font(Theme.font(.body)).foregroundStyle(theme.muted)
                }
                VStack(spacing: 0) {
                    choice("Continue in Personal", "Keep your own notes, tasks and calendar on this Mac.", .user, session.usePersonal)
                    Divider().overlay(theme.line)
                    choice("Create an organization", "Set up your first team and invite people.", .building) {
                        session.message = nil
                        self.form = .create
                    }
                    Divider().overlay(theme.line)
                    choice("Join an organization", "Enter an invite code from a team owner or admin.", .users) {
                        session.message = nil
                        self.form = .join
                    }
                }
                .padding(6).background(theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
                .overlay { RoundedRectangle(cornerRadius: Theme.Radius.panel).stroke(theme.line) }
                if let message = session.message {
                    WorkspaceNotice(message: message)
                    Button("Retry connection") { Task { await session.start() } }
                        .disabled(session.busy)
                } else {
                    Text("In Foglio Dev, teams and their tasks are stored on your local server.\nNotes stay on this Mac.")
                        .font(Theme.font(.label)).foregroundStyle(theme.muted).multilineTextAlignment(.center)
                }
            }
        }
        .frame(width: 488).padding(36)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.bg).tint(theme.accentDeep)
    }

    private func choice(_ title: String, _ hint: String, _ symbol: Glyph, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 15) {
                GlyphIcon(symbol, .large).foregroundStyle(theme.accentDeep)
                    .frame(width: 38, height: 38).background(theme.accentSoft, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(Theme.font(.heading, .semibold)).foregroundStyle(theme.text)
                    Text(hint).font(Theme.font(.label)).foregroundStyle(theme.muted)
                }
                Spacer()
                GlyphIcon(.chevronRight).foregroundStyle(theme.muted)
            }.padding(16).hoverHighlight(theme)
        }.buttonStyle(.flat).modifier(SettingsFocus(theme: theme)).disabled(session.busy)
    }
}

struct WorkspaceSwitcher: View {
    let session: WorkspaceSession
    @Environment(\.theme) private var theme
    private var title: String { session.activeTeam?.name ?? "Personal" }
    private var subtitle: String { session.activeOrganization?.name ?? "On this Mac" }

    var body: some View {
        Menu {
            Button { session.usePersonal() } label: {
                Label("Personal", icon: session.activeTeam == nil ? .check : .user)
            }
            ForEach(session.organizations) { org in
                SwiftUI.Section(org.name) {
                    ForEach(org.teams) { team in
                        Button { Task { await session.perform(.list, selecting: team.id) } } label: {
                            Label("\(team.name) · \(team.ticketKey)", icon: session.activeTeam == team ? .check : .users)
                        }
                    }
                }
            }
            Divider()
            Button("Manage organizations…", action: session.manageOrganizations)
        } label: {
            HStack(spacing: 9) {
                Group {
                    if let team = session.activeTeam { Text(team.name.prefix(1).uppercased()).font(Theme.font(.caption, .semibold)) }
                    else { GlyphIcon(.user, .small) }
                }
                .foregroundStyle(theme.text).frame(width: 24, height: 24)
                .background(theme.selected, in: RoundedRectangle(cornerRadius: Theme.Radius.control)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(Theme.font(.body, .semibold)).foregroundStyle(theme.text)
                    Text(subtitle).font(Theme.font(.caption)).foregroundStyle(theme.muted)
                }.lineLimit(1)
                Spacer(minLength: 0)
                GlyphIcon(.chevronsUpDown, .small).foregroundStyle(theme.muted)
            }.padding(.horizontal, 9).padding(.vertical, 7)
                .hoverHighlight(theme, cornerRadius: Theme.Radius.control)
        }
        .menuStyle(.button).buttonStyle(.flat).menuIndicator(.hidden)
        .disabled(session.busy).accessibilityLabel("Switch workspace").accessibilityValue("\(title), \(subtitle)")
        .help("\(title) · \(subtitle)\nSwitch workspace or manage organizations")
    }
}

struct WorkspaceConnection: View {
    let session: WorkspaceSession
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(session.connection == .connected ? theme.ok : theme.muted)
                .frame(width: 7, height: 7).accessibilityHidden(true)
            Text(session.refreshing ? "Checking…" : session.connection.rawValue)
                .font(Theme.font(.label, .medium)).foregroundStyle(theme.text)
        }.accessibilityElement(children: .combine).help("Connection to the local Foglio server")
    }
}

/// What the team shares, or what needs attention.
struct TeamSyncStatus: View {
    let session: WorkspaceSession
    @Environment(\.theme) private var theme

    var body: some View {
        if let conflict = session.syncConflict {
            Button(action: session.openConflict) {
                Text("\(conflict.ticketID) was also edited by a teammate. Open your version.")
                    .font(Theme.font(.caption)).foregroundStyle(theme.accentDeep).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }.buttonStyle(.flat).modifier(SettingsFocus(theme: theme))
        } else {
            Text(session.syncProblem ?? "Team tasks are shared. Notes stay on this Mac.")
                .font(Theme.font(.caption)).foregroundStyle(theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }
}
#endif
