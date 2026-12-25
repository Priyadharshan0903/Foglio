import SwiftUI

/// A page for each group of preferences, beside the list of pages.
struct SettingsView: View {
    @Bindable var state: AppState
    let store: Store
    #if FOGLIO_DEV
    @Environment(WorkspaceSession.self) private var workspaces: WorkspaceSession?
    #endif
    @State private var pane: SettingsPane
    private var theme: Theme { state.theme }

    init(state: AppState, store: Store, initialPane: SettingsPane = .appearance) {
        self.state = state; self.store = store
        _pane = State(initialValue: initialPane)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            navigation
            ColumnLine()
            ScrollView {
                page.frame(maxWidth: Theme.scaled(720)).frame(maxWidth: .infinity)
                    .padding(.horizontal, Theme.Size.gutter).padding(.vertical, 24)
            }.id(pane).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .pageBar(theme) { PageHeader(pane.title, subtitle: pane.subtitle) {}.overlay(alignment: .bottom) { PageLine() } }
        .onChange(of: state.requestedSettingsPane, initial: true) { _, requested in
            if let requested { pane = requested; state.requestedSettingsPane = nil }
        }
        .background(theme.page).tint(theme.accentDeep).environment(\.theme, theme)
            .preferredColorScheme(theme.isDark ? .dark : .light)
            #if FOGLIO_DEV
            .onChange(of: workspaces?.settingsRequest) { _, _ in pane = .organizations }
            #endif
    }

    private var panes: [SettingsPane] {
        #if FOGLIO_DEV
        SettingsPane.allCases.filter { $0 != .account || workspaces?.signIn != nil }
        #else
        SettingsPane.allCases
        #endif
    }

    private var navigation: some View {
        VStack(spacing: 2) {
            ForEach(panes) { item in SideRow(label: item.title, icon: item.symbol, active: pane == item) { pane = item } }
        }
        .padding(8).frame(width: Theme.scaled(190)).accessibilityElement(children: .contain).accessibilityLabel("Settings pages")
    }

    @ViewBuilder private var page: some View {
        switch pane {
        #if FOGLIO_DEV
        case .account:
            if let workspaces { AccountPage(session: workspaces) }
        case .organizations:
            if let workspaces { OrganizationsPage(session: workspaces) }
        case .integrations:
            if let workspaces { IntegrationsPage(session: workspaces) }
        #endif
        case .appearance: AppearanceSettings(state: state)
        case .text: TextSettings(state: state)
        case .workflow: TaskSettings(state: state, store: store)
        case .agents: AgentSettings(state: state)
        case .storage: StorageSettings(state: state, store: store)
        case .shortcuts: ShortcutSettings(state: state)
        }
    }
}
