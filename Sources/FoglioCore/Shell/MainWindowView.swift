import AppKit
import SwiftUI

/// The sidebar and the selected section, raised as a single page.
struct MainWindowView: View {
    @Bindable var state: AppState
    let store: Store
    let calendar: CalendarSource

    #if FOGLIO_DEV
    @Environment(WorkspaceSession.self) private var workspaces: WorkspaceSession?
    #endif

    /// Fixed while open, so saving a dragged width can't move the divider.
    @State private var openingWidth: CGFloat?

    /// Stays set while the task editor returns to its card.
    @State private var closingTask: TaskPresentation?
    @State private var windowWidth: CGFloat = 0

    private var theme: Theme { state.theme }

    /// The side panel lies over the right of the page, which keeps its full
    /// width. The rest of the page stays usable when enough of it shows.
    private var panelBesidePage: Bool {
        let page = windowWidth - (state.sidebarVisible ? state.sidebarWidth : 0) - state.sidePanelWidth
        return state.taskPlacement == .drawer && page >= Self.pageMinWidth
    }
    /// The page is covered while a dialog, or a side panel without room beside it, is open.
    private var pageCovered: Bool { state.searching || (state.taskEdit != nil && !panelBesidePage) }
    private static let pageMinWidth: CGFloat = 560

    var body: some View {
        NavigationSplitView(columnVisibility: Binding(
            get: { state.sidebarVisible ? .all : .detailOnly },
            set: { state.sidebarVisible = $0 != .detailOnly }
        )) {
            Sidebar(state: state, store: store)
                .ignoresSafeArea(.container, edges: .top)
                .toolbar(removing: .sidebarToggle)
                .navigationSplitViewColumnWidth(min: AppState.sidebarWidths.min, ideal: openingWidth ?? state.sidebarWidth,
                                                max: AppState.sidebarWidths.max)
        } detail: {
            VStack(spacing: 0) {
                #if FOGLIO_DEV
                if let workspaces, let message = workspaces.message, state.section != .settings {
                    NoticeBar(message) { Button("Dismiss") { workspaces.message = nil } }.padding(.horizontal, 12).padding(.vertical, 8)
                }
                #endif
                content.transition(.opacity)
            }
            .motion(Motion.fade, value: state.section)
            .overlay(alignment: .bottom) {
                if let deleted = state.deletedTask {
                    undoBar(deleted).padding(20).transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .motion(value: state.deletedTask?.id)
            .frame(minWidth: Self.pageMinWidth, maxWidth: .infinity, maxHeight: .infinity)
            .background(theme.page)
            // The page runs to the top of the window, so the native window
            // controls sit over the sidebar instead of a separate title bar.
            .ignoresSafeArea(.container, edges: .top)
        }
        .navigationSplitViewStyle(.balanced)
        .background(theme.page)
        .environment(\.sidebarVisible, $state.sidebarVisible)
        .onAppear { if openingWidth == nil { openingWidth = state.sidebarWidth } }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0 }
        // Keeps the keyboard out of the page while something is open over it.
        .disabled(pageCovered)
        .accessibilityHidden(pageCovered)
        .overlay {
            if let shown = state.taskEdit ?? closingTask {
                TaskEditorPanel(presentation: shown, state: state, store: store, besidePage: panelBesidePage,
                                onClosed: { if closingTask?.id == shown.id { closingTask = nil } })
                    .onChange(of: shown.id, initial: true) { closingTask = shown }
            }
        }
        .overlay {
            if state.searching {
                SearchPalette(state: state, store: store, teamActive: teamActive, workspaces: workspaceResults)
                    .transition(.opacity)
            }
        }
        .motion(Motion.fade, value: state.searching)
        .environment(\.theme, theme)
        .preferredColorScheme(state.theme.isDark ? .dark : .light)
    }

    private var workspaceResults: [SearchResult] {
        #if FOGLIO_DEV
        guard let workspaces, !workspaces.busy else { return [] }
        let personal = workspaces.activeTeam == nil ? [] : [
            SearchResult(id: "workspace-personal", group: "Switch workspace", title: "Personal", detail: "On this Mac",
                         mark: .symbol(.user), action: .switchWorkspace { workspaces.usePersonal() })
        ]
        return personal + workspaces.organizations.flatMap { organization in
            organization.teams.filter { $0 != workspaces.activeTeam }.map { team in
                SearchResult(id: "workspace-\(team.id)", group: "Switch workspace", title: team.name, detail: organization.name,
                             mark: .symbol(.users),
                             action: .switchWorkspace { Task { await workspaces.perform(.list, selecting: team.id) } })
            }
        }
        #else
        return []
        #endif
    }

    private func undoBar(_ task: TaskItem) -> some View {
        HStack(spacing: 14) {
            Text("Deleted “\(task.label)”").foregroundStyle(theme.text).lineLimit(1).frame(maxWidth: 320, alignment: .leading)
            Button("Undo") { store.addTask(task); state.forgetDeletedTask(in: store) }.foregroundStyle(theme.accentDeep)
            Button { state.forgetDeletedTask(in: store) } label: { GlyphIcon(.x, .small) }
                .foregroundStyle(theme.muted).help("Dismiss").accessibilityLabel("Dismiss")
        }
        .buttonStyle(.flat).font(Theme.font(.body, .medium)).padding(.horizontal, 16).frame(height: 40)
        .fixedSize().glassPanel(theme, cornerRadius: Theme.Radius.pill)
        .accessibilityElement(children: .contain)
    }

    // MARK: - Content

    private var teamActive: Bool {
        #if FOGLIO_DEV
        workspaces?.activeTeam != nil
        #else
        false
        #endif
    }

    @ViewBuilder
    private var content: some View {
        switch state.section {
        case .today:
            TodayView(state: state, store: store, calendar: calendar, teamActive: teamActive)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .notes:
            NotesView(state: state, store: store)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .tasks:
            #if FOGLIO_DEV
            if state.showingDeletedTasks, let workspaces, workspaces.activeTeam != nil {
                DeletedTasks(state: state, session: workspaces)
            } else {
                TasksView(state: state, store: store).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            #else
            TasksView(state: state, store: store)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            #endif
        case .settings:
            #if FOGLIO_DEV
            SettingsView(state: state, store: store, initialPane: workspaces == nil ? .appearance : .organizations)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            #else
            SettingsView(state: state, store: store)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            #endif
        case .calendar:
            CalendarView(state: state, store: store, calendar: calendar)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        #if FOGLIO_DEV
        case .inbox:
            if let workspaces { InboxView(session: workspaces).frame(maxWidth: .infinity, maxHeight: .infinity) }
        #endif
        }
    }
}
