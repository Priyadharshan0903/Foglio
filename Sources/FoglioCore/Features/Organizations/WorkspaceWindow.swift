#if FOGLIO_DEV
import SwiftUI

struct WorkspaceWindow: View {
    let session: WorkspaceSession
    let calendar: CalendarSource
    private var theme: Theme { session.state.theme }

    var body: some View {
        Group {
            if session.restoring {
                WelcomePage {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Checking team access…").font(Theme.font(.body)).foregroundStyle(theme.muted)
                    }
                }
            } else if session.onboarding {
                WorkspaceWelcome(session: session)
            } else {
                MainWindowView(state: session.state, store: session.store, calendar: calendar)
                    .id(session.store.root)
                    .environment(session)
            }
        }
        .motion(Motion.fade, value: session.restoring).motion(Motion.fade, value: session.onboarding)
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

/// Foglio's icon above centered content, for the screens shown before a workspace opens.
private struct WelcomePage<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.theme) private var theme

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 24) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high)
                        .frame(width: Theme.scaled(72), height: Theme.scaled(72)).accessibilityHidden(true)
                    content
                }
                .frame(maxWidth: Theme.scaled(460)).padding(.horizontal, 24).padding(.vertical, 40)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }.scrollBounceBehavior(.basedOnSize)
        }
        // The window has no title bar of its own to drag.
        .overlay(alignment: .top) { TitleBarArea().frame(height: 40).accessibilityHidden(true) }
        .background(theme.page).tint(theme.accentDeep)
    }
}

struct WorkspaceWelcome: View {
    let session: WorkspaceSession
    @Environment(\.theme) private var theme
    @State private var form: OrganizationForm.Mode?

    init(session: WorkspaceSession, form: OrganizationForm.Mode? = nil) {
        self.session = session; _form = State(initialValue: form)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        WelcomePage {
            VStack(spacing: 6) {
                Text(form?.title ?? "Welcome to Foglio").font(Theme.font(.display, .medium)).foregroundStyle(theme.text)
                    .accessibilityAddTraits(.isHeader)
                Text(form?.hint ?? "Choose where to start. You can switch at any time in the sidebar.")
                    .font(Theme.font(.body)).foregroundStyle(theme.muted).fixedSize(horizontal: false, vertical: true)
            }.multilineTextAlignment(.center).id(form?.title).transition(.opacity)
            // One card for the choices and the form, so it changes size between them.
            VStack(spacing: 0) {
                if let form {
                    SettingsBlock { OrganizationForm(session: session, mode: form) { show(nil) } }.padding(.top, -1).transition(.opacity)
                } else {
                    choices.transition(.opacity)
                }
            }
            .background(theme.card).clipShape(shape).overlay { shape.strokeBorder(theme.line).allowsHitTesting(false) }
            if form == nil {
                Group {
                    if let message = session.message {
                        NoticeBar(message) {
                            Button("Try again") { Task { await session.start() } }.disabled(session.busy)
                        }
                    } else {
                        Text("Teams and their tasks in Foglio Dev use your local server. Notes stay on this Mac.")
                            .font(Theme.font(.label)).foregroundStyle(theme.muted).multilineTextAlignment(.center)
                    }
                }.transition(.opacity)
            }
        }
    }

    private func show(_ mode: OrganizationForm.Mode?) {
        session.message = nil
        Motion.perform { form = mode }
    }

    private var choices: some View {
        VStack(spacing: 0) {
            choice("Continue in Personal", "Keep your own notes, tasks and calendar on this Mac.", .user, session.usePersonal)
            Rectangle().fill(theme.lineSoft).frame(height: 1).padding(.horizontal, 16)
            choice("Create an organization", "Set up your first team and invite people.", .building) { show(.create) }
            Rectangle().fill(theme.lineSoft).frame(height: 1).padding(.horizontal, 16)
            choice("Join an organization", "Enter an invite code from a team owner or admin.", .users) { show(.join) }
        }
    }

    private func choice(_ title: String, _ hint: String, _ symbol: Glyph, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                GlyphIcon(symbol, .large).foregroundStyle(theme.text)
                    .frame(width: Theme.scaled(38), height: Theme.scaled(38))
                    .background(theme.track, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(Theme.font(.body, .medium)).foregroundStyle(theme.text)
                    Text(hint).font(Theme.font(.label)).foregroundStyle(theme.muted)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                GlyphIcon(.chevronRight, .small).foregroundStyle(theme.muted)
            }
            .padding(.horizontal, 10).padding(.vertical, Theme.spaced(11))
            .hoverHighlight(theme, cornerRadius: Theme.Radius.control)
        }
        .buttonStyle(.flat).modifier(SettingsFocus()).padding(6).disabled(session.busy)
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
            }.buttonStyle(.flat).modifier(SettingsFocus())
        } else {
            Text(session.syncProblem ?? "Team tasks are shared. Notes stay on this Mac.")
                .font(Theme.font(.caption)).foregroundStyle(theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }
}
#endif
