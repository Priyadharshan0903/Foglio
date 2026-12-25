#if FOGLIO_DEV
import SwiftUI

/// The pull requests for a team task. Links are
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
            let task = store.tasks.first { $0.id == taskID && $0.ticketNumber != nil }
            HStack(spacing: 8) {
                Text("Development").font(Theme.font(.heading, .medium)).foregroundStyle(theme.text).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if let task { copyBranch(TaskPullRequest.branch(ticketID: task.ticketID, title: task.label)) }
            }.frame(minHeight: Theme.Size.control)
            if let task {
                hint("Put \(task.ticketID) in a branch name, or in a pull request’s title or description, to link it here.")
                if !pullRequests.isEmpty { list }
                if session.repositories?.isEmpty == true {
                    hint("Choose this team’s GitHub repositories in Settings → Integrations to see pull requests here.")
                } else {
                    if pullRequests.isEmpty { hint("No pull requests yet.") }
                    linkField
                }
            } else {
                hint("You can link pull requests once this task has its number.")
            }
            if let error {
                Text(error).font(Theme.font(.label)).foregroundStyle(theme.clay).fixedSize(horizontal: false, vertical: true)
            }
        }.task { await session.loadRepositories() }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(Theme.font(.label)).foregroundStyle(theme.muted).fixedSize(horizontal: false, vertical: true)
    }

    /// A shortcut. Any name with the ticket ID in it works.
    private func copyBranch(_ name: String) -> some View {
        Button {
            NSPasteboard.general.clearContents()
            copied = NSPasteboard.general.setString(name, forType: .string)
        } label: { Label(copied ? "Copied" : "Copy branch name", icon: copied ? .check : .copy) }
            .buttonStyle(.flat).font(Theme.font(.label)).foregroundStyle(theme.muted)
            .padding(.horizontal, 8).frame(height: Theme.Size.control).hoverHighlight(theme, cornerRadius: Theme.Radius.small)
            .help("Copy a suggested name: \(name)").fixedSize()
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
#endif
