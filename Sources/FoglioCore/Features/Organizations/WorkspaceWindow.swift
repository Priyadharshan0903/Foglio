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
                if NSApp.isActive { await session.refreshInbox() }
            }
        }
        // Also when the person joins their first team, signs in or signs out.
        .task(id: session.hasInbox) { await session.refreshInbox() }
        .task(id: session.activeTeam?.id) {
            guard session.activeTeam != nil else { return }
            while !Task.isCancelled {
                if NSApp.isActive { await session.syncTasks() }
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await session.refreshInbox() }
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

    private enum Page: Equatable { case deviceKey, signedOut, waiting, findingTeams, signedIn(Account), form(OrganizationForm.Mode) }
    private var page: Page {
        guard let signIn = session.signIn else { return form.map(Page.form) ?? .deviceKey }
        if signIn.waiting { return .waiting }
        guard let account = signIn.account else { return .signedOut }
        if session.findingTeams { return .findingTeams }
        return form.map(Page.form) ?? .signedIn(account)
    }

    private var title: String {
        switch page {
        case .deviceKey, .signedOut: "Welcome to Foglio"
        case .waiting: "Continue in your browser"
        case .findingTeams, .signedIn: "You’re signed in"
        case .form(let mode): mode.title
        }
    }

    private var hint: String {
        switch page {
        case .deviceKey: "Choose where to start. You can switch at any time in the sidebar."
        case .signedOut: "Sign in to work with your team, or keep everything on this Mac."
        case .waiting: "Finish signing in there. Foglio continues when you’re done."
        case .findingTeams: "Looking for your teams."
        case .signedIn: knowsTeams ? "Create an organization, or join one your team already uses." : "Foglio couldn’t load your teams yet."
        case .form(let mode): mode.hint
        }
    }

    /// Someone whose teams could not be loaded may already have one, so they are not asked to create it.
    private var knowsTeams: Bool { session.connection == .connected }

    private var notice: String? {
        switch page {
        case .signedOut: session.signIn?.problem?.message ?? session.message
        case .deviceKey, .signedIn: session.message
        default: nil
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        WelcomePage {
            VStack(spacing: 6) {
                Text(title).font(Theme.font(.display, .medium)).foregroundStyle(theme.text)
                    .accessibilityAddTraits(.isHeader)
                Text(hint).font(Theme.font(.body)).foregroundStyle(theme.muted).fixedSize(horizontal: false, vertical: true)
            }.multilineTextAlignment(.center).id(title).transition(.opacity)
            // One card for every page, so it changes size between them.
            VStack(spacing: 0) { card.transition(.opacity) }
                .frame(maxWidth: .infinity)
                .background(theme.card).clipShape(shape).overlay { shape.strokeBorder(theme.line).allowsHitTesting(false) }
            Group {
                if let notice {
                    NoticeBar(notice) {
                        if page != .signedOut {
                            Button("Try again") { Task { await retry() } }.disabled(session.busy)
                        }
                    }
                } else if page == .deviceKey {
                    Text("Team tasks and notes use your local server. Personal stays on this Mac.")
                        .font(Theme.font(.label)).foregroundStyle(theme.muted).multilineTextAlignment(.center)
                } else if page == .signedOut {
                    Text("New here? You can create an account on the next page.")
                        .font(Theme.font(.label)).foregroundStyle(theme.muted).multilineTextAlignment(.center)
                }
            }.transition(.opacity)
            if page == .signedOut, session.leavesTeamsBehind {
                Text("Teams you made without an account won’t appear after you sign in. Their files stay on this Mac.")
                    .font(Theme.font(.label)).foregroundStyle(theme.muted).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .motion(Motion.fade, value: page)
    }

    private func retry() async {
        if session.signIn == nil { await session.start() } else { await session.findTeams() }
    }

    private func show(_ mode: OrganizationForm.Mode?) {
        session.message = nil
        Motion.perform { form = mode }
    }

    @ViewBuilder private var card: some View {
        switch page {
        case .deviceKey:
            personal; divider; create; divider; join
        case .signedOut:
            Button { Task { await session.startSignIn() } } label: { Text("Sign in").frame(maxWidth: .infinity) }
                .buttonStyle(.primaryAction).keyboardShortcut(.defaultAction).padding(16)
            divider; leave
        case .waiting:
            VStack(spacing: 16) {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Waiting for you to sign in…").font(Theme.font(.body)).foregroundStyle(theme.text)
                }.accessibilityElement(children: .combine)
                HStack(spacing: 8) {
                    Button("Cancel") { session.signIn?.cancel() }.keyboardShortcut(.cancelAction)
                    Button("Open browser again") { Task { await session.startSignIn() } }
                }.buttonStyle(.secondaryAction)
            }.padding(20)
        case .findingTeams:
            ProgressView().controlSize(.small).padding(24).accessibilityLabel("Looking for your teams")
        case .signedIn(let account):
            person(account); divider
            if knowsTeams { create; divider; join; divider }
            leave
        case .form(let mode):
            SettingsBlock { OrganizationForm(session: session, mode: mode) { show(nil) } }.padding(.top, -1)
        }
    }

    private var divider: some View { Rectangle().fill(theme.lineSoft).frame(height: 1).padding(.horizontal, 16) }
    private var personal: some View {
        choice("Continue in Personal", "Keep your own notes, tasks and calendar on this Mac.", .user, session.usePersonal)
    }
    private var create: some View {
        choice("Create an organization", "Set up your first team and invite people.", .building) { show(.create) }
    }
    private var join: some View {
        choice("Join an organization", "Enter an invite code from a team owner or admin.", .users) { show(.join) }
    }

    /// Someone who came here from a team can go back to it without signing in.
    @ViewBuilder private var leave: some View {
        if let team = session.activeTeam {
            choice("Go back to \(team.name)", "Keep working. Your changes are sent later.", .arrowLeft, session.closeSignIn)
        } else { personal }
    }

    private func person(_ account: Account) -> some View {
        AccountSummary(account: account) {
            Button("Use another account") { Task { await session.signOut() } }.disabled(session.busy)
        }.padding(.horizontal, 16).padding(.vertical, Theme.spaced(14))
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
            ForEach(session.needsSignIn ? [] : session.organizations) { org in
                SwiftUI.Section(org.name) {
                    ForEach(org.teams) { team in
                        Button { Task { await session.perform(.list, selecting: team.id) } } label: {
                            Label("\(team.name) · \(team.ticketKey)", icon: session.activeTeam == team ? .check : .users)
                        }
                    }
                }
            }
            Divider()
            if session.needsSignIn {
                Button("Sign in…", action: session.showSignIn)
            } else {
                Button("Manage organizations…", action: session.manageOrganizations)
                if session.signIn != nil { Button("Account…", action: session.showAccount) }
            }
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
    @State private var sharing = false

    /// Without a minimum width, the text wraps at every word when the window is measured, and
    /// the window cannot be made shorter than that.
    var body: some View {
        VStack(alignment: .leading, spacing: 4) { status }.frame(minWidth: 170, maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var status: some View {
        if let conflict = session.syncConflict {
            Button(action: session.openConflict) {
                link("\(conflict.ticketID) was also edited by a teammate. Open your version.")
            }.buttonStyle(.flat).modifier(SettingsFocus())
        } else if let conflict = session.noteConflict {
            Button(action: session.openNoteConflict) { link(conflict.message) }.buttonStyle(.flat).modifier(SettingsFocus())
        } else if let undone = session.undoneEdit {
            Button(action: session.dismissUndoneEdit) { link("\(undone) Dismiss.") }.buttonStyle(.flat).modifier(SettingsFocus())
        } else if session.needsSignIn {
            Button(action: session.showSignIn) {
                link("You’re signed out. Sign in to sync your team’s tasks and notes.")
            }.buttonStyle(.flat).modifier(SettingsFocus())
        } else {
            Text(session.syncProblem ?? "Team tasks and notes are shared. Attached files stay on this Mac.")
                .font(Theme.font(.caption)).foregroundStyle(theme.muted).fixedSize(horizontal: false, vertical: true)
            let unshared = session.store.unsharedNotes
            if !unshared.isEmpty { older(unshared) }
        }
    }

    /// These were written while this line said that notes stay on this Mac.
    private func older(_ notes: [Note]) -> some View {
        let one = notes.count == 1
        return Button { sharing = true } label: {
            link(one ? "1 older note is only on this Mac. Share it…" : "\(notes.count) older notes are only on this Mac. Share them…")
        }
        .buttonStyle(.flat).modifier(SettingsFocus())
        .confirmationDialog(one ? "Share “\(notes[0].displayTitle)” with your team?" : "Share \(notes.count) notes with your team?",
                            isPresented: $sharing, titleVisibility: .visible) {
            Button(one ? "Share note" : "Share \(notes.count) notes") { session.store.shareNotes(notes.map(\.id)) }
        } message: {
            Text("Foglio did not share notes when you wrote \(one ? "this one" : "these"). Everyone in \(session.activeTeam?.name ?? "the team") will be able to read and change \(one ? "it" : "them. To share only some, use the options of each note").")
        }
    }

    private func link(_ text: String) -> some View {
        Text(text).font(Theme.font(.caption)).foregroundStyle(theme.accentDeep).multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}
#endif
