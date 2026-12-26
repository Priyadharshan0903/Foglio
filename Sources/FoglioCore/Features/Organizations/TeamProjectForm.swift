#if FOGLIO_DEV
import SwiftUI

/// Adds a project to the team, or edits one that any of its teams share.
struct TeamProjectForm: View {
    let session: WorkspaceSession
    let theme: Theme
    /// `nil` for a new one.
    let project: TeamProject?
    let open: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var details: String
    @State private var status: TeamProject.Status
    @State private var lead: UUID?
    @State private var start: Date?
    @State private var target: Date?
    @State private var choosingStart = false
    @State private var choosingTarget = false
    @State private var working = false
    @State private var error: String?
    @State private var deleting = false
    @FocusState private var focused: Field?
    private enum Field { case name, details }

    init(session: WorkspaceSession, theme: Theme, project: TeamProject? = nil, open: @escaping (String) -> Void = { _ in }) {
        self.session = session; self.theme = theme; self.project = project; self.open = open
        _name = State(initialValue: project?.name ?? ""); _details = State(initialValue: project?.description ?? "")
        _status = State(initialValue: project?.status ?? .backlog); _lead = State(initialValue: project?.leadId)
        _start = State(initialValue: project?.startOn?.date()); _target = State(initialValue: project?.targetOn?.date())
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var datesFit: Bool { start == nil || target == nil || CalendarDay(start!) <= CalendarDay(target!) }
    private var valid: Bool { (1...120).contains(trimmed.unicodeScalars.count) && datesFit }
    /// As it is now, because sharing it takes effect at once.
    private var current: TeamProject? { project.flatMap { known in session.store.plan.projects.first { $0.id == known.id } } }
    private var canManage: Bool { session.activeOrganization?.canManage == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(project == nil ? "New project" : "Edit project").font(Theme.font(.title, .medium)).accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    field("Name") {
                        TextField("Name", text: $name, prompt: Text("Website refresh").foregroundStyle(theme.muted)).font(Theme.font(.body))
                            .focused($focused, equals: .name).inputField(focused: focused == .name).onSubmit(save)
                    }
                    field("Description") {
                        TextField("Description", text: $details, prompt: Text("What it is for and when it is done").foregroundStyle(theme.muted), axis: .vertical)
                            .font(Theme.font(.body)).lineLimit(3...8).focused($focused, equals: .details).inputField(focused: focused == .details, multiline: true)
                    }
                    HStack(alignment: .top, spacing: 14) {
                        field("Status") {
                            ThemedDropdown(title: "Status", theme: theme, value: status.label, field: true, options: TeamProject.Status.allCases.map { value in
                                DropdownOption(value.label, selected: value == status) { status = value }
                            })
                        }
                        field("Lead") {
                            ThemedDropdown(title: "Lead", theme: theme, value: leadName, symbol: .user, field: true, placeholder: lead == nil, search: "Find a person",
                                           bestFirst: true, noMatches: "Nobody on this team matches", options: leads)
                        }
                    }
                    HStack(alignment: .top, spacing: 14) {
                        field("Start") { ThemedDatePicker(selection: $start, isPresented: $choosingStart, theme: theme, title: "Start date") }
                        field("Target") { ThemedDatePicker(selection: $target, isPresented: $choosingTarget, theme: theme, title: "Target date") }
                    }
                    if !datesFit { NoticeBar("The target date is before the start date.") }
                    if canManage, let current { teams(current) }
                }.padding(1)
            }
            if let error { NoticeBar(error) }
            HStack(spacing: 8) {
                if canManage, project != nil { Button("Delete…") { deleting = true }.buttonStyle(.secondaryAction).disabled(working) }
                Spacer()
                if working { ProgressView().controlSize(.small).accessibilityLabel("Saving") }
                Button("Cancel") { dismiss() }.buttonStyle(.secondaryAction).keyboardShortcut(.cancelAction)
                Button(project == nil ? "Create project" : "Save", action: save).buttonStyle(.primaryAction).disabled(!valid || working).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: Theme.scaled(520), height: Theme.scaled(canManage && project != nil && !others.isEmpty ? 600 : 480))
        .foregroundStyle(theme.text).environment(\.theme, theme)
        .onAppear { if project == nil { focused = .name } }
        .task { await session.loadPeople() }
        .alert("Delete “\(project?.name ?? "")”?", isPresented: $deleting) {
            Button("Delete", role: .destructive) { if let project { run({ await session.delete(project) }, then: { dismiss() }) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("It goes away in every team that shares it. Its tasks stay, without a project.") }
        .sheetSurface(theme)
    }

    private func field(_ label: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(Theme.font(.label, .medium)).accessibilityHidden(true)
            content()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var leadName: String {
        guard let lead else { return "No lead" }
        return session.store.people.first { $0.id == lead }?.label ?? "Someone outside this team"
    }
    private var leads: [DropdownOption] {
        var nobody = DropdownOption("No lead", .minus, selected: lead == nil) { lead = nil }
        nobody.searchable = false
        return session.store.assignablePeople.map { person in
            DropdownOption(person.label, .user, selected: lead == person.id, hint: session.store.detail(of: person.id)) { lead = person.id }
        } + [nobody]
    }

    private var others: [WorkspaceTeam] { session.activeOrganization?.teams.filter { $0.id != session.activeTeam?.id } ?? [] }
    @ViewBuilder private func teams(_ project: TeamProject) -> some View {
        if !others.isEmpty {
            field("Shared with") {
                VStack(spacing: 0) {
                    ForEach(others) { team in
                        HStack {
                            Text(team.name).font(Theme.font(.body)).lineLimit(1)
                            Spacer(minLength: 8)
                            Toggle(team.name, isOn: Binding(get: { project.teamIds.contains(team.id) }, set: { on in
                                run({ await session.share(project, with: team.id, on) }) {}
                            })).labelsHidden().toggleStyle(.switch).controlSize(.small).tint(theme.accent).disabled(working)
                        }.padding(.horizontal, 12).frame(height: Theme.scaled(38))
                    }
                }.background(theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
                    .overlay { RoundedRectangle(cornerRadius: Theme.Radius.card).strokeBorder(theme.line).allowsHitTesting(false) }
            }
        }
    }

    /// Only what changed, so a teammate's edit to another field stays.
    static func changes(_ project: TeamProject?, name: String, details: String, status: TeamProject.Status, lead: UUID?, start: CalendarDay?, target: CalendarDay?) -> [String: Any] {
        var fields: [String: Any] = [:]
        if name != project?.name { fields["name"] = name }
        if details != project?.description ?? "" { fields["description"] = details }
        if status != project?.status ?? .backlog { fields["status"] = status.rawValue }
        if lead != project?.leadId { fields["leadId"] = lead?.uuidString ?? NSNull() }
        if start != project?.startOn { fields["startOn"] = start?.text ?? NSNull() }
        if target != project?.targetOn { fields["targetOn"] = target?.text ?? NSNull() }
        return fields
    }

    private func save() {
        guard valid else { return }
        let fields = Self.changes(project, name: trimmed, details: details, status: status, lead: lead, start: start.map { CalendarDay($0) }, target: target.map { CalendarDay($0) })
        run({ await session.save(TeamProject.self, id: project?.id, fields: fields) }) {
            if project == nil { open(trimmed) }
            dismiss()
        }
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

extension TeamProject {
    /// Its state in a few words, for the page of the project.
    func summary(people: [TeamPerson]) -> String {
        let lead = leadId.map { id in people.first { $0.id == id }?.label ?? "Someone outside this team" }
        let day = { (day: CalendarDay?) in day?.date()?.formatted(.dateTime.day().month(.abbreviated)) }
        let dates: String? = switch (day(startOn), day(targetOn)) {
        case let (start?, target?): "\(start) – \(target)"
        case let (start?, nil): "From \(start)"
        case let (nil, target?): "Until \(target)"
        case (nil, nil): nil
        }
        return [status.label, lead.map { "Led by \($0)" }, dates].compactMap { $0 }.joined(separator: " · ")
    }
}
#endif
