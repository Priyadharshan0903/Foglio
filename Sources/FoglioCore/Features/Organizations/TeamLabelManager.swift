#if FOGLIO_DEV
import SwiftUI

/// The team's labels, which any member can change.
struct TeamLabelManager: View {
    let session: WorkspaceSession
    let theme: Theme
    @Environment(\.dismiss) private var dismiss
    @State private var editing: TeamLabel?
    @State private var name = ""
    @State private var color: String?
    @State private var working = false
    @State private var error: String?
    @State private var deleting: TeamLabel?
    @FocusState private var naming: Bool

    init(session: WorkspaceSession, theme: Theme, editing label: TeamLabel? = nil) {
        self.session = session; self.theme = theme
        _editing = State(initialValue: label); _name = State(initialValue: label?.name ?? ""); _color = State(initialValue: label?.color)
    }

    private var labels: [TeamLabel] { session.store.plan.labels }
    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Labels").font(Theme.font(.title, .medium)).accessibilityAddTraits(.isHeader)
                    Text("Everyone on the team uses and changes the same labels.").font(Theme.font(.body)).foregroundStyle(theme.muted)
                }
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(.secondaryAction).keyboardShortcut(.cancelAction)
            }
            if labels.isEmpty {
                Text("No labels yet. Add one here, or type a new one on a task.").font(Theme.font(.body)).foregroundStyle(theme.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) { ForEach(Array(labels.enumerated()), id: \.element.id) { row($1, first: $0 == 0) } }
                        .background(theme.card).clipShape(shape).overlay { shape.strokeBorder(theme.line).allowsHitTesting(false) }
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Text(editing == nil ? "Add a label" : "Edit label").font(Theme.font(.heading, .semibold)).accessibilityAddTraits(.isHeader)
                HStack(spacing: 8) {
                    TextField("Label name", text: $name).font(Theme.font(.body)).focused($naming).inputField(focused: naming).onSubmit(save)
                    MarkColorField(color: $color, theme: theme)
                    if editing != nil { Button("Cancel", action: stop).buttonStyle(.secondaryAction) }
                    Button(editing == nil ? "Add" : "Save", action: save).buttonStyle(.primaryAction)
                        .disabled(working || !(1...80).contains(trimmed.unicodeScalars.count))
                }
                if let error { NoticeBar(error) }
            }
        }
        .padding(24).frame(width: Theme.scaled(520), height: Theme.scaled(560)).foregroundStyle(theme.text).environment(\.theme, theme)
        .alert("Delete “\(deleting?.name ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { label in
            Button("Delete", role: .destructive) { run({ await session.delete(label) }) { if editing?.id == label.id { stop() } } }
            Button("Cancel", role: .cancel) {}
        } message: { label in
            let count = uses(label)
            Text(count == 0 ? "No task on this Mac uses it." : "It comes off \(count == 1 ? "one task" : "\(count) tasks"), for everyone on the team.")
        }
        .sheetSurface(theme)
    }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous) }

    private func uses(_ label: TeamLabel) -> Int { session.store.tasks.filter { $0.labels?.contains(label.name) == true }.count }

    private func row(_ label: TeamLabel, first: Bool) -> some View {
        let count = uses(label)
        return HStack(spacing: 4) {
            Circle().fill(session.store.plan.color(ofLabel: label.name, theme)).frame(width: 9, height: 9).padding(.trailing, 8).accessibilityHidden(true)
            Text(label.name).font(Theme.font(.body, .medium)).lineLimit(1).help(label.name)
            Spacer(minLength: 8)
            Text(count == 1 ? "1 task" : "\(count) tasks").font(Theme.font(.label)).monospacedDigit().foregroundStyle(theme.muted).padding(.trailing, 6)
            action(.pencil, "Edit \(label.name)") { editing = label; name = label.name; color = label.color; error = nil; naming = true }
            action(.trash, "Delete \(label.name)") { deleting = label }
        }
        .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, Theme.spaced(6))
        .background(editing?.id == label.id ? theme.accentSoft : .clear)
        .overlay(alignment: .top) { if !first { Rectangle().fill(theme.lineSoft).frame(height: 1) } }
    }

    private func action(_ icon: Glyph, _ label: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            GlyphIcon(icon).foregroundStyle(theme.muted).iconButtonFrame().hoverHighlight(theme, cornerRadius: Theme.Radius.control)
        }.buttonStyle(.flat).disabled(working).help(label).accessibilityLabel(label)
    }

    private func save() {
        guard (1...80).contains(trimmed.unicodeScalars.count) else { return }
        var fields: [String: Any] = [:]
        if trimmed != editing?.name { fields["name"] = trimmed }
        if color != editing?.color { fields["color"] = color ?? NSNull() }
        run({ await session.save(TeamLabel.self, id: editing?.id, fields: fields) }, then: stop)
    }
    private func stop() { editing = nil; name = ""; color = nil; error = nil }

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
