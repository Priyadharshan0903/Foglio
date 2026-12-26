import SwiftUI

/// Workspace, sections and projects. Counts show open work only.
struct Sidebar: View {
    @Bindable var state: AppState
    let store: Store
    #if FOGLIO_DEV
    @Environment(WorkspaceSession.self) private var workspaces: WorkspaceSession?
    @State private var addingProject = false
    @State private var editedProject: TeamProject?
    #endif
    @Namespace private var selection
    private var theme: Theme { state.theme.onSidebar }
    private var openTasks: [TaskItem] { store.tasks.filter { !$0.done } }

    private var teamActive: Bool {
        #if FOGLIO_DEV
        workspaces?.activeTeam != nil
        #else
        false
        #endif
    }

    /// Projects that still have work in them, a team's open ones, and the one being viewed.
    private var projects: [(name: String, count: Int)] {
        var counts: [String: Int] = [:]
        for task in openTasks { if let name = task.project, !name.isEmpty { counts[name, default: 0] += 1 } }
        for project in store.plan.projects where !project.status.isClosed && counts[project.name] == nil { counts[project.name] = 0 }
        if let current = state.taskProject, counts[current] == nil { counts[current] = 0 }
        return counts.map { ($0.key, $0.value) }.sorted { $0.0.localizedStandardCompare($1.0) == .orderedAscending }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // The native window controls sit on the left of this row.
            HStack { Spacer(); SidebarToggle() }.frame(height: 36)
                .background { TitleBarArea().accessibilityHidden(true) }
            #if FOGLIO_DEV
            if let workspaces { WorkspaceSwitcher(session: workspaces).padding(.bottom, 10) }
            #endif
            SidebarSearch(action: openSearch).padding(.bottom, 8)
            ForEach(Section.primaryItems(teamActive: teamActive)) { item in
                row(item.label, count: item == .tasks ? openTasks.count : 0,
                    active: state.section == item && (item != .tasks || state.taskProject == nil),
                    action: { open(item) }) { GlyphIcon(item.icon) }
            }
            #if FOGLIO_DEV
            if let workspaces, workspaces.hasInbox {
                row(Section.inbox.label, count: workspaces.inbox.unread, counted: "unread", active: state.section == .inbox, action: { open(.inbox) }) {
                    GlyphIcon(Section.inbox.icon)
                }
            }
            #endif
            if projects.isEmpty && !teamActive { Spacer(minLength: 0) } else {
                HStack(spacing: 0) {
                    Text("Projects").font(Theme.font(.caption, .semibold)).foregroundStyle(theme.muted).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 4)
                    #if FOGLIO_DEV
                    if teamActive {
                        Button { addingProject = true } label: {
                            GlyphIcon(.plus, .small).foregroundStyle(theme.muted).frame(width: Theme.scaled(20), height: Theme.scaled(20))
                                .hoverHighlight(theme, cornerRadius: Theme.Radius.small)
                        }.buttonStyle(.flat).help("New project").accessibilityLabel("New project")
                    }
                    #endif
                }.padding(.leading, 9).padding(.trailing, 5).frame(height: Theme.scaled(20)).padding(.top, 16).padding(.bottom, 4)
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(projects, id: \.name) { project in
                            row(project.name, count: project.count,
                                active: state.section == .tasks && state.taskProject == project.name,
                                action: { open(.tasks, project: project.name) }) {
                                ProjectMark(name: project.name, store: store)
                            }
                            .contextMenu {
                                #if FOGLIO_DEV
                                if let known = store.plan.project(named: project.name) { Button("Edit Project…") { editedProject = known } }
                                #endif
                                ProjectLogoActions(name: project.name, store: store)
                            }
                        }
                    }
                }.scrollIndicators(.never)
            }
            #if FOGLIO_DEV
            if let workspaces, teamActive {
                VStack(alignment: .leading, spacing: 4) {
                    WorkspaceConnection(session: workspaces)
                    TeamSyncStatus(session: workspaces)
                }.padding(.horizontal, 9).padding(.vertical, 10)
            }
            #endif
            agentStatus
            Rectangle().fill(theme.lineSoft).frame(height: 1).padding(.horizontal, 9).padding(.vertical, 6).accessibilityHidden(true)
            row(Section.settings.label, active: state.section == .settings, action: { open(.settings) }) {
                GlyphIcon(Section.settings.icon)
            }
        }
        .environment(\.theme, theme)
        #if FOGLIO_DEV
        .sheet(isPresented: $addingProject) {
            if let workspaces { TeamProjectForm(session: workspaces, theme: state.theme) { open(.tasks, project: $0) } }
        }
        .sheet(item: $editedProject) { project in if let workspaces { TeamProjectForm(session: workspaces, theme: state.theme, project: project) } }
        #endif
        .padding(.horizontal, 10).padding(.bottom, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // A sidebar color chosen in Settings is shown as it is.
        .background {
            let glass = Glass.available && theme.sidebar == nil
            ZStack {
                if glass { DesktopBlur() }
                theme.chrome.opacity(glass ? Glass.Film.sidebar.opacity : 1)
            }.ignoresSafeArea().accessibilityHidden(true)
        }
        .motion(value: state.section).motion(value: state.taskProject)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            // Widths outside the range are the sidebar sliding in or out.
            if state.sidebarVisible, width >= AppState.sidebarWidths.min, width <= AppState.sidebarWidths.max { state.sidebarWidth = width }
        }
    }

    /// Whether agents can reach this workspace, shown only while connections are
    /// allowed. It opens their settings.
    @ViewBuilder private var agentStatus: some View {
        let status = state.agentConnectorStatus
        if status != .off {
            let failed = if case .failed = status { true } else { false }
            Button {
                state.requestedSettingsPane = .agents
                open(.settings)
            } label: {
                HStack(spacing: 8) {
                    Circle().fill(failed ? theme.attention : theme.done).frame(width: 7, height: 7)
                    Text(failed ? "Agents can’t connect" : "Agents can connect").font(Theme.font(.label)).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(theme.muted).padding(.horizontal, 9).frame(height: Theme.Size.control)
                .hoverHighlight(theme, cornerRadius: Theme.Radius.control)
            }
            .buttonStyle(.flat).help(status.label).accessibilityLabel("Agent connections: \(status.label)")
        }
    }

    /// Follows ⌘K, which waits while a workspace is being opened.
    private func openSearch() {
        #if FOGLIO_DEV
        if let workspaces, !workspaces.canCapture { return }
        #endif
        state.searching = true
    }

    private func open(_ section: Section, project: String? = nil) {
        state.search = ""
        state.endNoteSelection()
        state.taskProject = project
        state.section = section
    }

    private func row<Leading: View>(_ label: String, count: Int = 0, counted: String = "open", active: Bool, action: @escaping () -> Void,
                                    @ViewBuilder leading: () -> Leading) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                leading().foregroundStyle(active ? theme.onAccent : theme.muted)
                Text(label).font(Theme.font(.body, active ? .semibold : .regular)).lineLimit(1)
                Spacer(minLength: 4)
                if count > 0 { Text("\(count)").font(Theme.font(.caption, active ? .semibold : .regular)).monospacedDigit()
                    .foregroundStyle(active ? theme.onAccent.opacity(0.85) : theme.muted)
                    .contentTransition(.numericText()).motion(value: count) }
            }
            .foregroundStyle(active ? theme.onAccent : theme.text)
            .padding(.horizontal, 9).frame(height: Theme.Size.row)
            .background {
                if active { SidebarSelection(theme: theme).matchedGeometryEffect(id: "selection", in: selection) }
            }
            .hoverHighlight(theme, cornerRadius: Theme.Radius.control, active: !active)
        }
        .buttonStyle(.flat).help(label)
        .accessibilityLabel(count > 0 ? "\(label), \(count) \(counted)" : label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// Opens the search palette. It looks like a field, because that is where
/// people expect to find search, but typing happens in the palette.
private struct SidebarSearch: View {
    let action: () -> Void
    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
        Button(action: action) {
            HStack(spacing: 9) {
                GlyphIcon(.search)
                Text("Search…").font(Theme.font(.body)).lineLimit(1)
                Spacer(minLength: 4)
                ShortcutLabel("⌘K").font(Theme.font(.caption))
            }
            .foregroundStyle(theme.muted)
            .padding(.horizontal, 9).frame(height: Theme.Size.control)
            .background(hovering ? theme.selected : theme.hover, in: shape)
            .overlay { shape.strokeBorder(theme.lineSoft).allowsHitTesting(false) }
        }
        .buttonStyle(.flat).onHover { hovering = $0 }.motion(Motion.fade, value: hovering)
        .help("Search tasks, notes and commands (⌘K)").accessibilityLabel("Search")
    }
}

/// The highlight that slides between rows: the accent, so the current page is
/// clear at a glance on any sidebar color.
private struct SidebarSelection: View {
    let theme: Theme
    var body: some View {
        RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous).fill(theme.accent)
    }
}
