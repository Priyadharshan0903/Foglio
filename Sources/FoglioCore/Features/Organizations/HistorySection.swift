#if FOGLIO_DEV
import SwiftUI

/// Who created a team task and what each edit changed. It is read when the task opens,
/// because edits made here are sent only after it closes.
struct HistorySection: View {
    let taskID: UUID
    let session: WorkspaceSession
    @State private var history: TaskHistory?
    @State private var error: String?
    @State private var working = false
    @State private var expanded = false
    @Environment(\.theme) private var theme

    private static let preview = 5
    private var entries: [TaskHistory.Entry] { (history?.entries ?? []).filter { $0.deed != nil || !$0.knownChanges.isEmpty } }
    private var shown: ArraySlice<TaskHistory.Entry> { expanded ? entries[...] : entries.prefix(Self.preview) }
    private var hidesSome: Bool { shown.count < entries.count || history?.hasMore == true }
    private var text: TaskHistoryText {
        TaskHistoryText(ticketKey: session.activeTeam?.ticketKey ?? "", members: session.activeOrganization.flatMap { session.members(of: $0.id) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("History").font(Theme.font(.heading, .medium)).foregroundStyle(theme.text).accessibilityAddTraits(.isHeader)
                .frame(minHeight: Theme.Size.control)
            ForEach(shown) { row($0, text) }
            if let error {
                HStack(spacing: 10) {
                    Text(error).font(Theme.font(.label)).foregroundStyle(theme.clay).fixedSize(horizontal: false, vertical: true)
                    Button("Try again") { Task { await load() } }.buttonStyle(.secondaryAction).disabled(working)
                }
            } else if history == nil {
                ProgressView().controlSize(.small).accessibilityLabel("Loading history")
            } else if hidesSome {
                Button("Show earlier", action: showEarlier).buttonStyle(.secondaryAction).disabled(working)
            }
        }.task(id: taskID) { await load() }
    }

    private func row(_ entry: TaskHistory.Entry, _ text: TaskHistoryText) -> some View {
        let person = text.person(entry.actorId)
        return HStack(alignment: .top, spacing: 10) {
            Text(person.prefix(1).uppercased()).font(Theme.font(.label, .semibold)).foregroundStyle(theme.text)
                .frame(width: Theme.scaled(24), height: Theme.scaled(24)).background(theme.track, in: Circle()).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(person).font(Theme.font(.body, .medium)).foregroundStyle(theme.text).lineLimit(1)
                    if let deed = entry.deed { Text(deed).font(Theme.font(.body)).foregroundStyle(theme.muted).fixedSize() }
                    Spacer(minLength: 8)
                    Text(TaskHistoryText.time(entry.occurredAt)).font(Theme.font(.label)).monospacedDigit().foregroundStyle(theme.muted).fixedSize()
                }.frame(minHeight: Theme.scaled(24))
                ForEach(entry.knownChanges, id: \.field) { field, change in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(field.label).foregroundStyle(theme.muted).frame(width: Theme.scaled(82), alignment: .leading)
                        values(of: change, field, text)
                    }
                }.font(Theme.font(.label))
            }
        }.accessibilityElement(children: .combine)
    }

    /// Titles are long, so the old and the new one get their own lines.
    @ViewBuilder private func values(of change: TaskHistory.Change, _ field: TaskHistory.Field, _ text: TaskHistoryText) -> some View {
        let before = text.text(change.before, of: field), after = text.text(change.after, of: field)
        Group {
            switch field {
            case .description: Text("Edited").foregroundStyle(theme.text)
            case .title:
                VStack(alignment: .leading, spacing: 3) {
                    Text(before).strikethrough().foregroundStyle(theme.muted)
                    Text(after).foregroundStyle(theme.text)
                }.accessibilityElement(children: .ignore).accessibilityLabel("from \(before) to \(after)")
            default:
                (Text("\(before)  →  ").foregroundStyle(theme.muted) + Text(after).foregroundStyle(theme.text))
                    .accessibilityLabel("from \(before) to \(after)")
            }
        }.fixedSize(horizontal: false, vertical: true)
    }

    private func showEarlier() {
        guard shown.count == entries.count else { return Motion.perform { expanded = true } }
        Task { await load(before: history?.entries.last?.seq) }
    }

    private func load(before: Int? = nil) async {
        guard !working else { return }
        working = true
        defer { working = false }
        switch await session.history(of: taskID, before: before) {
        case .success(let page):
            error = nil
            if before != nil { expanded = true }
            history = TaskHistory(entries: before == nil ? page.entries : (history?.entries ?? []) + page.entries, hasMore: page.hasMore)
        case .failure(let problem): error = problem.message
        case nil: break
        }
    }
}
#endif
