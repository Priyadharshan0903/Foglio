#if FOGLIO_DEV
import SwiftUI

/// The team's cycles, newest first. Any member can add and edit them.
struct TeamCycleManager: View {
    let session: WorkspaceSession
    let theme: Theme
    @Environment(\.dismiss) private var dismiss
    @State private var editing: TeamCycle?
    @State private var name = ""
    @State private var start: Date?
    @State private var end: Date?
    @State private var choosingStart = false
    @State private var choosingEnd = false
    @State private var working = false
    @State private var error: String?
    @State private var deleting: TeamCycle?
    @FocusState private var naming: Bool

    init(session: WorkspaceSession, theme: Theme, editing cycle: TeamCycle? = nil) {
        self.session = session; self.theme = theme
        let days = cycle.map { ($0.startsOn, $0.endsOn) } ?? TeamCycle.next(after: session.store.plan.cycles)
        _editing = State(initialValue: cycle); _name = State(initialValue: cycle?.name ?? "")
        _start = State(initialValue: days.0.date()); _end = State(initialValue: days.1.date())
    }

    private var cycles: [TeamCycle] { session.store.plan.cycles }
    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var days: (CalendarDay, CalendarDay)? {
        guard let start, let end, CalendarDay(start) <= CalendarDay(end) else { return nil }
        return (CalendarDay(start), CalendarDay(end))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Cycles").font(Theme.font(.title, .medium)).accessibilityAddTraits(.isHeader)
                    Text("Plan the team’s work in periods of a week or more.").font(Theme.font(.body)).foregroundStyle(theme.muted)
                }
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(.secondaryAction).keyboardShortcut(.cancelAction)
            }
            if cycles.isEmpty {
                Text("No cycles yet.").font(Theme.font(.body)).foregroundStyle(theme.muted).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) { ForEach(Array(cycles.reversed().enumerated()), id: \.element.id) { row($1, first: $0 == 0) } }
                        .background(theme.card).clipShape(shape).overlay { shape.strokeBorder(theme.line).allowsHitTesting(false) }
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Text(editing.map { "Edit cycle \($0.number)" } ?? "Add a cycle").font(Theme.font(.heading, .semibold)).accessibilityAddTraits(.isHeader)
                TextField("Name (optional)", text: $name).font(Theme.font(.body)).focused($naming).inputField(focused: naming).onSubmit(save)
                HStack(spacing: 8) {
                    ThemedDatePicker(selection: $start, isPresented: $choosingStart, theme: theme, title: "First day")
                    ThemedDatePicker(selection: $end, isPresented: $choosingEnd, theme: theme, title: "Last day")
                    if editing != nil { Button("Cancel", action: stop).buttonStyle(.secondaryAction) }
                    Button(editing == nil ? "Add" : "Save", action: save).buttonStyle(.primaryAction).disabled(working || days == nil || trimmed.unicodeScalars.count > 80)
                }
                if let start, let end, CalendarDay(start) > CalendarDay(end) { NoticeBar("The last day is before the first day.") }
                if let error { NoticeBar(error) }
            }
        }
        .padding(24).frame(width: Theme.scaled(560), height: Theme.scaled(580)).foregroundStyle(theme.text).environment(\.theme, theme)
        .alert("Delete \(deleting?.label ?? "")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { cycle in
            Button("Delete", role: .destructive) { run({ await session.delete(cycle) }, then: stop) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("Its tasks stay, without a cycle.") }
        .sheetSurface(theme)
    }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous) }

    private func row(_ cycle: TeamCycle, first: Bool) -> some View {
        let tasks = session.store.tasks.filter { $0.cycleID == cycle.id }, done = tasks.filter(\.done).count
        let running = cycle.phase() == .running
        return HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(cycle.label).font(Theme.font(.body, .medium)).lineLimit(1).help(cycle.label)
                    if running {
                        Text("Now").font(Theme.font(.caption, .semibold)).foregroundStyle(theme.accentDeep).padding(.horizontal, 6).frame(height: Theme.scaled(18))
                            .background(theme.accentSoft, in: RoundedRectangle(cornerRadius: Theme.Radius.small))
                    }
                }
                Text(cycle.dates).font(Theme.font(.label)).foregroundStyle(theme.muted)
            }.accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            if !tasks.isEmpty { Text("\(done) of \(tasks.count) done").font(Theme.font(.label)).monospacedDigit().foregroundStyle(theme.muted).padding(.trailing, 6) }
            action(.pencil, "Edit \(cycle.label)") { edit(cycle) }
            if session.activeOrganization?.canManage == true { action(.trash, "Delete \(cycle.label)") { deleting = cycle } }
        }
        .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, Theme.spaced(8))
        .background(editing?.id == cycle.id ? theme.accentSoft : .clear)
        .overlay(alignment: .top) { if !first { Rectangle().fill(theme.lineSoft).frame(height: 1) } }
    }

    private func action(_ icon: Glyph, _ label: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            GlyphIcon(icon).foregroundStyle(theme.muted).iconButtonFrame().hoverHighlight(theme, cornerRadius: Theme.Radius.control)
        }.buttonStyle(.flat).disabled(working).help(label).accessibilityLabel(label)
    }

    private func edit(_ cycle: TeamCycle) {
        editing = cycle; name = cycle.name ?? ""; start = cycle.startsOn.date(); end = cycle.endsOn.date(); error = nil; naming = true
    }
    private func stop() {
        let next = TeamCycle.next(after: cycles)
        editing = nil; name = ""; start = next.0.date(); end = next.1.date(); error = nil
    }

    private func save() {
        guard let days, trimmed.unicodeScalars.count <= 80 else { return }
        var fields: [String: Any] = [:]
        if trimmed != editing?.name ?? "" { fields["name"] = trimmed.isEmpty ? NSNull() : trimmed }
        if days.0 != editing?.startsOn { fields["startsOn"] = days.0.text }
        if days.1 != editing?.endsOn { fields["endsOn"] = days.1.text }
        run({ await session.save(TeamCycle.self, id: editing?.id, fields: fields) }, then: stop)
    }

    private func run(_ change: @escaping () async -> String?, then finish: @escaping () -> Void) {
        guard !working else { return }
        working = true
        Task {
            error = await change()
            working = false
            if error == nil { finish() }
        }
    }
}
#endif
