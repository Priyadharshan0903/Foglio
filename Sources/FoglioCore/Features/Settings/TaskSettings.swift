import SwiftUI

struct TaskSettings: View {
    @Bindable var state: AppState
    let store: Store
    @State private var managingStatuses = false
    private var access = StatusEditingAccess()
    #if FOGLIO_DEV
    @Environment(WorkspaceSession.self) private var workspaces: WorkspaceSession?
    @State private var managingLabels = false
    @State private var managingCycles = false
    #endif
    private var theme: Theme { state.theme }

    init(state: AppState, store: Store) { self.state = state; self.store = store }

    var body: some View {
        let editing = access.editing(store)
        return VStack(spacing: 28) {
            SettingsCard("Task editor") {
                SettingsRow("Open tasks in", hint: "New tasks open the same way. The side panel lies over the right of the page, which keeps its full width.") {
                    SegmentedControl(title: "Open tasks in", selection: $state.taskPlacement, options: TaskPlacement.allCases.map { ($0, $0.label) })
                }
                SettingsToggle("Close on outside click", hint: "Clicking outside a dialog, or a side panel that covers the page, closes the task. Unsaved changes always ask first.", isOn: $state.closeTaskOnOutsideClick)
            }
            SettingsCard("Board") {
                SettingsRow("Statuses", hint: "The steps your work moves through, in the order of the board." + (editing == nil ? " Owners and admins can change them." : "")) {
                    if editing != nil { Button("Manage statuses…") { managingStatuses = true }.buttonStyle(.secondaryAction) }
                }
                SettingsBlock {
                    FlowLayout(spacing: 6, lineSpacing: 6) {
                        ForEach(store.statuses) { status in
                            HStack(spacing: 6) {
                                StatusMark(status: status)
                                Text(status.name).font(Theme.font(.label)).foregroundStyle(theme.text).lineLimit(1)
                            }
                            .padding(.horizontal, 9).frame(height: Theme.scaled(26))
                            .background(theme.track, in: RoundedRectangle(cornerRadius: Theme.Radius.small))
                        }
                    }
                }
            }
            #if FOGLIO_DEV
            if let workspaces, workspaces.activeTeam != nil {
                SettingsCard("Labels") {
                    SettingsRow("Team labels", hint: "Everyone on the team uses and changes the same labels.") {
                        Button("Manage labels…") { managingLabels = true }.buttonStyle(.secondaryAction)
                    }
                    if !store.plan.labels.isEmpty {
                        SettingsBlock {
                            FlowLayout(spacing: 6, lineSpacing: 6) {
                                ForEach(store.plan.labels) { ColorTag(text: $0.name, color: store.plan.color(ofLabel: $0.name, theme)) }
                            }
                        }
                    }
                }
                .sheet(isPresented: $managingLabels) { TeamLabelManager(session: workspaces, theme: theme) }
                SettingsCard("Cycles") {
                    let running = store.plan.cycles.first { $0.phase() == .running }
                    SettingsRow("Team cycles", hint: running.map { "\($0.label) runs now, \($0.dates)." } ?? "Plan the team’s work in periods of a week or more.") {
                        Button("Manage cycles…") { managingCycles = true }.buttonStyle(.secondaryAction)
                    }
                }
                .sheet(isPresented: $managingCycles) { TeamCycleManager(session: workspaces, theme: theme) }
            }
            #endif
        }
        .sheet(isPresented: $managingStatuses) { TaskStatusManager(store: store, theme: theme, editing: editing) }
    }
}
