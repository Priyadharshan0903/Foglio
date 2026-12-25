import SwiftUI

/// Workspace, sections and projects. Counts show open work only.
struct Sidebar: View {
    @Bindable var state: AppState
    let store: Store
    #if FOGLIO_DEV
    @Environment(WorkspaceSession.self) private var workspaces: WorkspaceSession?
    #endif
    @Namespace private var selection
    private var theme: Theme { state.theme }
    private var openTasks: [TaskItem] { store.tasks.filter { !$0.done } }

    private var teamActive: Bool {
        #if FOGLIO_DEV
        workspaces?.activeTeam != nil
        #else
        false
        #endif
    }

    /// Projects that still have work in them, plus the one being viewed.
    private var projects: [(name: String, count: Int)] {
        var counts: [String: Int] = [:]
        for task in openTasks { if let name = task.project, !name.isEmpty { counts[name, default: 0] += 1 } }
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
            Button { state.searching = true } label: {
                HStack(spacing: 9) {
                    Image(systemName: "magnifyingglass").font(.system(size: 12)).frame(width: 15)
                    Text("Search").font(Typo.sans(13))
                    Spacer(minLength: 4)
                    Text("⌘K").font(Typo.sans(11))
                }
                .foregroundStyle(theme.muted).padding(.horizontal, 9).frame(height: 30)
                .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(theme.line) }
                .hoverHighlight(theme, cornerRadius: 7)
            }
            .buttonStyle(.flat)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { state.searchAnchor = $0 }
            .opacity(state.searching ? 0 : 1)
            .padding(.bottom, 10).help("Search tasks, notes and commands")
            ForEach(Section.primaryItems(teamActive: teamActive)) { item in
                row(item.label, count: item == .tasks ? openTasks.count : 0,
                    active: state.section == item && (item != .tasks || state.taskProject == nil),
                    action: { open(item) }) { IconView(icon: item.icon, size: 16) }
            }
            if projects.isEmpty { Spacer(minLength: 0) } else {
                Text("Projects").font(Typo.sans(11, .medium)).foregroundStyle(theme.muted)
                    .padding(.horizontal, 9).padding(.top, 18).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(projects, id: \.name) { project in
                            row(project.name, count: project.count,
                                active: state.section == .tasks && state.taskProject == project.name,
                                action: { open(.tasks, project: project.name) }) {
                                ProjectMark(name: project.name).frame(width: 15)
                            }
                        }
                    }
                }.scrollIndicators(.never)
            }
            #if FOGLIO_DEV
            if let workspaces, teamActive {
                VStack(alignment: .leading, spacing: 4) {
                    WorkspaceConnection(session: workspaces)
                    Text("Saved on this Mac only").font(Typo.sans(11)).foregroundStyle(theme.muted)
                }.padding(.horizontal, 9).padding(.vertical, 10)
            }
            #endif
            row(Section.settings.label, active: state.section == .settings, action: { open(.settings) }) {
                IconView(icon: Section.settings.icon, size: 16)
            }
        }
        .padding(.horizontal, 10).padding(.bottom, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // Tints the system's glass with the palette, or replaces older materials.
        .background { theme.chrome.opacity(Glass.available ? 0.7 : 1).ignoresSafeArea() }
        .motion(value: state.section).motion(value: state.taskProject)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            // Widths outside the range are the sidebar sliding in or out.
            if state.sidebarVisible, width >= AppState.sidebarWidths.min, width <= AppState.sidebarWidths.max { state.sidebarWidth = width }
        }
    }

    private func open(_ section: Section, project: String? = nil) {
        state.search = ""
        state.endNoteSelection()
        state.taskProject = project
        state.section = section
    }

    private func row<Leading: View>(_ label: String, count: Int = 0, active: Bool, action: @escaping () -> Void,
                                    @ViewBuilder leading: () -> Leading) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                leading()
                Text(label).font(Typo.sans(13, active ? .medium : .regular)).lineLimit(1)
                Spacer(minLength: 4)
                if count > 0 { Text("\(count)").font(Typo.sans(11)).monospacedDigit().foregroundStyle(theme.muted)
                    .contentTransition(.numericText()).motion(value: count) }
            }
            .foregroundStyle(active ? theme.text : theme.muted)
            .padding(.horizontal, 9).frame(height: 30)
            .background {
                // One highlight that slides between rows.
                if active { Color.clear.selectionHighlight(theme, in: selection) }
            }
            .hoverHighlight(theme, cornerRadius: 7, active: !active)
        }
        .buttonStyle(.flat).help(label)
        .accessibilityLabel(count > 0 ? "\(label), \(count) open" : label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
