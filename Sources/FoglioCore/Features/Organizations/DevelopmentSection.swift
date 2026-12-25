#if FOGLIO_DEV
import SwiftUI

/// The code for a team task: a branch name to use, and its pull requests. Links are
/// saved at once and are not part of the task's draft.
struct DevelopmentSection: View {
    let taskID: UUID
    let store: Store
    let session: WorkspaceSession
    @State private var url = ""
    @State private var error: String?
    @State private var working = false
    @State private var copied = false
    @Environment(\.theme) private var theme

    private var pullRequests: [TaskPullRequest] { store.pullRequests[taskID] ?? [] }
    private var link: String { url.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Development").font(Theme.font(.heading, .medium)).foregroundStyle(theme.text).accessibilityAddTraits(.isHeader)
            if let task = store.tasks.first(where: { $0.id == taskID }), task.ticketNumber != nil {
                branch(TaskPullRequest.branch(ticketID: task.ticketID, title: task.label))
                if !pullRequests.isEmpty { list }
                if session.repositories?.isEmpty == true {
                    hint("Connect a GitHub repository in Settings → Organizations to see pull requests here.")
                } else {
                    if pullRequests.isEmpty { hint("No pull requests yet.") }
                    linkField
                }
            } else {
                hint("A branch name and pull requests appear here once this task has its number.")
            }
            if let error {
                Text(error).font(Theme.font(.label)).foregroundStyle(theme.clay).fixedSize(horizontal: false, vertical: true)
            }
        }.task { await session.loadRepositories() }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(Theme.font(.label)).foregroundStyle(theme.muted).fixedSize(horizontal: false, vertical: true)
    }

    private func branch(_ name: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(name).font(Theme.code(.label)).foregroundStyle(theme.text).textSelection(.enabled)
                    .lineLimit(1).truncationMode(.middle).help(name)
                Spacer(minLength: 0)
                Button {
                    NSPasteboard.general.clearContents()
                    copied = NSPasteboard.general.setString(name, forType: .string)
                } label: { Label(copied ? "Copied" : "Copy branch name", icon: copied ? .check : .copy) }
                    .buttonStyle(.secondaryAction).fixedSize()
            }.padding(.leading, 12).padding(.trailing, 5).frame(height: Theme.Size.listRow)
                .background(theme.track, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
            hint("Pull requests from this branch are linked automatically.")
        }
    }

    private var list: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control)
        return VStack(spacing: 0) {
            ForEach(pullRequests) { item in
                row(item).overlay(alignment: .bottom) {
                    if item.id != pullRequests.last?.id { Rectangle().fill(theme.lineSoft).frame(height: 1) }
                }
            }
        }.clipShape(shape).overlay { shape.strokeBorder(theme.line).allowsHitTesting(false) }
    }

    private func row(_ item: TaskPullRequest) -> some View {
        HStack(spacing: 10) {
            Button { if let page = item.page { NSWorkspace.shared.open(page) } } label: {
                HStack(spacing: 10) {
                    GlyphIcon(.pullRequest).foregroundStyle(item.status.color(theme))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(Theme.font(.body)).foregroundStyle(theme.text).lineLimit(1)
                        Text(item.name).font(Theme.font(.caption)).monospacedDigit().foregroundStyle(theme.muted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Text(item.status.label).font(Theme.font(.label, .medium)).foregroundStyle(item.status.color(theme)).fixedSize()
                }.frame(maxHeight: .infinity).contentShape(Rectangle())
            }.buttonStyle(.flat).disabled(item.page == nil).help("Open \(item.name) on GitHub")
                .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
                .accessibilityLabel("\(item.title), \(item.name), \(item.status.label)").accessibilityHint("Opens GitHub")
            Button("Unlink") { run { await session.unlink(item, from: taskID) } }
                .buttonStyle(.flat).font(Theme.font(.label)).foregroundStyle(theme.muted)
                .padding(.horizontal, 8).frame(height: Theme.Size.control).hoverHighlight(theme, cornerRadius: Theme.Radius.small)
                .disabled(working).accessibilityLabel("Unlink \(item.name)")
        }
        .padding(.leading, 12).padding(.trailing, 4).frame(height: Theme.scaled(48))
        .hoverHighlight(theme, cornerRadius: 0)
    }

    private var linkField: some View {
        HStack(spacing: 6) {
            GlyphIcon(.link, .small).foregroundStyle(theme.muted).accessibilityHidden(true)
            TextField("Pull request link", text: $url, prompt: Text("Paste a pull request link").foregroundStyle(theme.muted)).textFieldStyle(.plain).font(Theme.font(.body))
                .foregroundStyle(theme.text).onSubmit(submit).accessibilityLabel("Pull request link")
            if working { ProgressView().controlSize(.small) }
            if !link.isEmpty { Button("Link", action: submit).buttonStyle(.secondaryAction).disabled(working) }
        }.padding(.leading, 12).padding(.trailing, 5).frame(height: Theme.Size.listRow)
            .overlay { RoundedRectangle(cornerRadius: Theme.Radius.control).strokeBorder(theme.line) }
    }

    private func submit() {
        guard !link.isEmpty else { return }
        run {
            let problem = await session.linkPullRequest(link, to: taskID)
            if problem == nil { url = "" }
            return problem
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

/// The GitHub repositories whose pull requests a team can see.
struct TeamRepositories: View {
    let session: WorkspaceSession
    let canManage: Bool
    @State private var name = ""
    @State private var error: String?
    @State private var working = false
    @State private var removing: TeamRepository?
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("GitHub repositories").font(Theme.font(.label, .medium)).foregroundStyle(theme.text).accessibilityAddTraits(.isHeader)
            Text("Everyone on this team can see the titles and reviews of linked pull requests.")
                .font(Theme.font(.label)).foregroundStyle(theme.muted).fixedSize(horizontal: false, vertical: true)
            ForEach(session.repositories ?? []) { repository in
                HStack(spacing: 8) {
                    GlyphIcon(.pullRequest, .small).foregroundStyle(theme.muted).accessibilityHidden(true)
                    Text(repository.name).font(Theme.font(.body)).foregroundStyle(theme.text).lineLimit(1)
                    Spacer(minLength: 0)
                    if canManage {
                        Button("Disconnect") { removing = repository }.buttonStyle(.flat).font(Theme.font(.label)).foregroundStyle(theme.muted)
                            .modifier(SettingsFocus(theme: theme)).disabled(working).accessibilityLabel("Disconnect \(repository.name)")
                    }
                }.frame(height: Theme.Size.control)
            }
            if canManage {
                HStack(spacing: 8) {
                    TextField("GitHub repository", text: $name, prompt: Text("owner/repository").foregroundStyle(theme.muted)).textFieldStyle(.plain).font(Theme.font(.body)).foregroundStyle(theme.text)
                        .padding(.horizontal, 10).frame(height: Theme.scaled(33))
                        .background(theme.field, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
                        .overlay { RoundedRectangle(cornerRadius: Theme.Radius.control).stroke(theme.line) }
                        .accessibilityLabel("GitHub repository").onSubmit(connect)
                    Button("Connect", action: connect).buttonStyle(OrganizationButton(theme: theme))
                        .modifier(SettingsFocus(theme: theme)).disabled(working || name.isEmpty)
                }
            } else if session.repositories?.isEmpty == true {
                Text("No repository is connected. Ask an owner or admin to connect one.").font(Theme.font(.label)).foregroundStyle(theme.muted)
            }
            if let error { WorkspaceNotice(message: error) }
        }
        .task(id: session.activeTeam?.id) { await session.loadRepositories() }
        .alert("Disconnect \(removing?.name ?? "")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { repository in
            Button("Disconnect", role: .destructive) { run { await session.disconnect(repository) } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("Its pull requests disappear from this team’s tasks. The tasks stay.") }
    }

    private func connect() {
        let repository = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !repository.isEmpty else { return }
        run {
            let problem = await session.connect(repository)
            if problem == nil { name = "" }
            return problem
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
