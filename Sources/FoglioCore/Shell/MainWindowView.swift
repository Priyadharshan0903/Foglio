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
    @FocusState private var searchFocused: Bool
    /// Whether this view currently owns an `NSCursor` push — see `searchField`.
    @State private var cursorPushed = false

    static let headerHeight: CGFloat = 44

    private var theme: Theme { state.theme }

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(state: state, store: store)
            VStack(spacing: 0) {
                header
                Divider().overlay(theme.line)
                #if FOGLIO_DEV
                if let workspaces, let message = workspaces.message, state.section != .settings {
                    HStack {
                        WorkspaceNotice(message: message)
                        Spacer()
                        Button("Dismiss") { workspaces.message = nil }.buttonStyle(.flat).foregroundStyle(theme.accentDeep)
                    }.padding(10).background(theme.accentSoft)
                }
                #endif
                if let deleted = state.deletedTask { undoBar(deleted) }
                content
            }
            .background(theme.page)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(theme.line).allowsHitTesting(false))
            .padding([.vertical, .trailing], 8)
        }
        .background(theme.chrome)
        .accessibilityHidden(state.searching)
        .overlay {
            if state.searching {
                SearchPalette(state: state, store: store, teamActive: teamActive, workspaces: workspaceResults)
            }
        }
        // The page runs to the top of the window, so the native window
        // controls sit in the sidebar instead of a separate title bar.
        .ignoresSafeArea(.container, edges: .top)
        .environment(\.theme, theme)
        .preferredColorScheme(state.theme.isDark ? .dark : .light)
        .sheet(item: $state.taskEdit) { presentation in
            TaskDetailEditor(task: presentation.task, isNew: presentation.isNew, store: store, theme: theme,
                             closeOnOutsideClick: $state.closeTaskOnOutsideClick,
                             onClose: { state.taskEdit = nil },
                             onDelete: { state.deleteTask(presentation.task, in: store); state.taskEdit = nil })
        }
        .onChange(of: state.searchFocusRequests) { _, _ in searchFocused = true }
    }

    private var workspaceResults: [SearchResult] {
        #if FOGLIO_DEV
        guard let workspaces, !workspaces.busy else { return [] }
        let personal = workspaces.activeTeam == nil ? [] : [
            SearchResult(id: "workspace-personal", group: "Switch workspace", title: "Personal", detail: "On this Mac",
                         mark: .symbol("person"), action: .switchWorkspace { workspaces.usePersonal() })
        ]
        return personal + workspaces.organizations.flatMap { organization in
            organization.teams.filter { $0 != workspaces.activeTeam }.map { team in
                SearchResult(id: "workspace-\(team.id)", group: "Switch workspace", title: team.name, detail: organization.name,
                             mark: .symbol("person.2"),
                             action: .switchWorkspace { Task { await workspaces.perform(.list, selecting: team.id) } })
            }
        }
        #else
        return []
        #endif
    }

    private func undoBar(_ task: TaskItem) -> some View {
        HStack(spacing: 14) {
            Text("Deleted “\(task.label)”").foregroundStyle(theme.text).lineLimit(1)
            Spacer()
            Button("Undo") { store.addTask(task); state.deletedTask = nil }.foregroundStyle(theme.accentDeep)
            Button("Dismiss") { state.deletedTask = nil }.foregroundStyle(theme.muted)
        }
        .buttonStyle(.flat).font(Typo.sans(12.5)).padding(.horizontal, 20).frame(height: 36).background(theme.track)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1) }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 12) {
            Text(state.section.label).font(Typo.sans(13, .semibold)).foregroundStyle(theme.text)
            Spacer(minLength: 12)
            if [.notes, .tasks].contains(state.section) {
                searchField
            }
        }
        .padding(.leading, 20).padding(.trailing, 10)
        .frame(height: Self.headerHeight)
    }

    private var searchField: some View {
        HStack(spacing: 7) {
            magnifier

            TextField(searchPlaceholder, text: $state.search)
                .textFieldStyle(.plain)
                .font(Typo.sans(12.5))
                .foregroundStyle(theme.text)
                .focused($searchFocused)
                .onSubmit { searchFocused = false }

            // Without this a filter can be left applied with no obvious way
            // back — the field looks inert once focus moves away.
            if !state.search.isEmpty {
                Button {
                    state.search = ""
                    searchFocused = false
                } label: {
                    Text("×")
                        .font(.system(size: 13))
                        .foregroundStyle(theme.muted)
                        .frame(width: 14, height: 14)
                }
                .buttonStyle(.flat)
                .help("Clear search (⎋)")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(width: 232)
        .background(theme.field)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(theme.line, lineWidth: 1)
        )
        // Only the text field itself accepted a click, and it is 15pt tall
        // inside a 27pt pill — so the magnifier, the 6pt of padding above and
        // below, and the empty run to the right of the caret all did nothing.
        // Hit-testing the window confirmed it: clicks outside that middle band
        // landed on the hosting view and were dropped. The whole pill is the
        // control, so the whole pill focuses it.
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .onTapGesture { searchFocused = true }
        .onHover { inside in
            // Guarded: `push`/`pop` are a stack, and a double push (SwiftUI can
            // repeat an enter) would leave the I-beam stuck over the whole app.
            guard inside != cursorPushed else { return }
            cursorPushed = inside
            if inside { NSCursor.iBeam.push() } else { NSCursor.pop() }
        }
        .help("Filter this page (⌘F)")
    }

    private var searchPlaceholder: String {
        switch state.section {
        case .notes: state.showingDeletedNotes ? "Filter deleted notes" : "Filter notes"
        case .tasks: "Filter tasks"
        default: "Filter"
        }
    }

    private var magnifier: some View {
        // M11 4a7 7 0 100 14 7 7 0 000-14 M16.2 16.2L20 20  (:108)
        Path { p in
            p.addEllipse(in: CGRect(x: 4, y: 4, width: 14, height: 14))
            p.move(to: CGPoint(x: 16.2, y: 16.2))
            p.addLine(to: CGPoint(x: 20, y: 20))
        }
        .applying(CGAffineTransform(scaleX: 13.0 / 24, y: 13.0 / 24))
        .stroke(theme.muted, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
        .frame(width: 13, height: 13)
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
            TasksView(state: state, store: store)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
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
        }
    }
}
