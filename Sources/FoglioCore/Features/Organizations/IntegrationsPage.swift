#if FOGLIO_DEV
import SwiftUI

/// Connects the active team's organization to GitHub. The browser does the signing in, so
/// Foglio never sees a GitHub password.
struct IntegrationsPage: View {
    let session: WorkspaceSession
    @State private var search = ""
    @State private var error: String?
    @State private var working = false
    @State private var disconnecting: GitHubAccount?
    @Environment(\.theme) private var theme

    private var organization: Organization? { session.activeOrganization }
    private var isOwner: Bool { organization?.role == "owner" }
    private var canManage: Bool { organization?.canManage == true }
    private var accounts: [GitHubAccount] { session.github?.accounts ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 0) {
                header.padding(20)
                if session.waitingForGitHub { row { waiting } }
                if let error { row { WorkspaceNotice(message: error) } }
                if let note { row { hint(note) } }
                ForEach(accounts) { account in row { accountRow(account) } }
                if let team = session.activeTeam, !choices.isEmpty { row { repositories(team) } }
            }
            .background(theme.surface).clipShape(RoundedRectangle(cornerRadius: Theme.Radius.panel))
            .overlay { RoundedRectangle(cornerRadius: Theme.Radius.panel).strokeBorder(theme.line).allowsHitTesting(false) }
        }
        .task(id: session.activeTeam?.id) { error = await session.loadGitHub() }
        .task(id: session.waitingForGitHub) { await session.waitForGitHub() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { error = await session.loadGitHub() }
        }
        .alert("Disconnect \(disconnecting?.name ?? "")?", isPresented: Binding(get: { disconnecting != nil }, set: { if !$0 { disconnecting = nil } }),
               presenting: disconnecting) { account in
            Button("Disconnect", role: .destructive) { run { await session.disconnectGitHub(account) } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("Its pull requests disappear from every team’s tasks. Your tasks stay.") }
    }

    private func row<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content().padding(20).frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(Theme.font(.label)).foregroundStyle(theme.muted).fixedSize(horizontal: false, vertical: true)
    }

    private var header: some View {
        HStack(spacing: 14) {
            GlyphIcon(.github, .large).foregroundStyle(theme.text).frame(width: 40, height: 40)
                .background(theme.track, in: RoundedRectangle(cornerRadius: Theme.Radius.card)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("GitHub").font(Theme.font(.heading, .semibold)).foregroundStyle(theme.text).accessibilityAddTraits(.isHeader)
                hint("Show pull requests and reviews on your team’s tasks.")
            }
            Spacer(minLength: 0)
            if isOwner, session.github?.available == true, !session.waitingForGitHub {
                Button(accounts.isEmpty ? "Connect GitHub" : "Add account") { run { await session.connectGitHub() } }
                    .buttonStyle(OrganizationButton(theme: theme, primary: accounts.isEmpty)).modifier(SettingsFocus(theme: theme))
                    .disabled(working).fixedSize()
            }
        }
    }

    private var note: String? {
        guard let organization else { return "Switch to a team in the sidebar to connect GitHub. Personal stays on this Mac." }
        guard let github = session.github else { return error == nil ? "Checking GitHub…" : nil }
        if !github.available { return "GitHub isn’t set up on this server. Run make github-app, then make dev-backend." }
        guard accounts.isEmpty, !session.waitingForGitHub else { return nil }
        return isOwner ? "You choose the repositories on GitHub. Foglio can read pull requests but can’t change anything."
            : "Only an organization owner can connect GitHub. Ask an owner of \(organization.name) to set it up."
    }

    private var waiting: some View {
        HStack(spacing: 14) {
            ProgressView().controlSize(.small)
            VStack(alignment: .leading, spacing: 3) {
                Text("Finish in your browser").font(Theme.font(.body, .medium)).foregroundStyle(theme.text)
                hint("Choose the repositories on GitHub, then come back here.")
            }
            Spacer(minLength: 0)
            Button("Cancel") { session.waitingForGitHub = false }.buttonStyle(.secondaryAction).fixedSize()
        }
    }

    private func accountRow(_ account: GitHubAccount) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(account.name).font(Theme.font(.body, .medium)).foregroundStyle(theme.text).lineLimit(1)
                if account.suspended { hint("Suspended on GitHub. Resume it there to see pull requests.") }
                else { Text("Connected").font(Theme.font(.label)).foregroundStyle(theme.ok) }
            }
            Spacer(minLength: 0)
            if canManage, let page = account.settingsPage {
                Button("Manage on GitHub") { NSWorkspace.shared.open(page) }.buttonStyle(.secondaryAction).fixedSize()
                    .help("Choose which repositories \(account.name) shares").accessibilityLabel("Manage \(account.name) on GitHub")
            }
            if isOwner {
                Button("Disconnect") { disconnecting = account }.buttonStyle(.secondaryAction).fixedSize()
                    .disabled(working).accessibilityLabel("Disconnect \(account.name)")
            }
        }
    }

    private struct Choice: Identifiable {
        let id: Int, name: String, note: String?
    }

    /// Shared repositories, then any the team still has from somewhere else.
    private var choices: [Choice] {
        let shared = accounts.flatMap(\.repositories)
        let known = Set(shared.map(\.id))
        return shared.map { Choice(id: $0.id, name: $0.name, note: $0.isPrivate ? "Private" : nil) }
            + (session.repositories ?? []).filter { !known.contains($0.id) }
                .map { Choice(id: $0.id, name: $0.name, note: canManage ? "Not shared by a connected GitHub account" : nil) }
    }

    private func repositories(_ team: WorkspaceTeam) -> some View {
        let query = search.trimmingCharacters(in: .whitespaces)
        let found = choices.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Repositories for \(team.name)").font(Theme.font(.body, .medium)).foregroundStyle(theme.text).accessibilityAddTraits(.isHeader)
                hint("Everyone in \(team.name) can see pull request titles and reviews from the ones you turn on.")
            }
            if choices.count > 8 {
                TextField("Search repositories", text: $search, prompt: Text("Search repositories").foregroundStyle(theme.muted))
                    .textFieldStyle(.plain).font(Theme.font(.body)).foregroundStyle(theme.text)
                    .padding(.horizontal, 10).frame(height: Theme.scaled(33))
                    .background(theme.field, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
                    .overlay { RoundedRectangle(cornerRadius: Theme.Radius.control).strokeBorder(theme.line) }
            }
            if found.isEmpty { hint("No repository matches “\(query)”.") }
            LazyVStack(spacing: 0) {
                ForEach(found) { choice in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(choice.name).font(Theme.font(.body)).foregroundStyle(theme.text).lineLimit(1).truncationMode(.middle)
                            if let note = choice.note { Text(note).font(Theme.font(.caption)).foregroundStyle(theme.muted) }
                        }
                        Spacer(minLength: 0)
                        if session.changingRepository == choice.id { ProgressView().controlSize(.small) }
                        if canManage {
                            Toggle(choice.name, isOn: Binding(get: { session.shows(choice.id) }, set: { on in
                                run { await session.show(on, repository: choice.id) }
                            })).labelsHidden().toggleStyle(SettingsSwitch(theme: theme)).disabled(working)
                        }
                    }.frame(minHeight: Theme.scaled(46))
                        .overlay(alignment: .top) { Rectangle().fill(theme.lineSoft).frame(height: 1) }
                }
            }
        }
    }

    private func run(_ change: @escaping () async -> String?) {
        guard !working else { return }
        working = true
        Task {
            error = await change()
            working = false
        }
    }
}
#endif
