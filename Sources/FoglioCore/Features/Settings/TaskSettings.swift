import SwiftUI

struct TaskSettings: View {
    @Bindable var state: AppState
    let store: Store
    @State private var managingStatuses = false
    private var theme: Theme { state.theme }

    var body: some View {
        VStack(spacing: 28) {
            SettingsCard("Task editor") {
                SettingsRow("Open tasks in", hint: "New tasks always open in a dialog.") {
                    SegmentedControl(title: "Open tasks in", selection: $state.taskPlacement, options: TaskPlacement.allCases.map { ($0, $0.label) })
                }
                SettingsToggle("Close on outside click", hint: "Clicking outside closes the task. Unsaved changes always ask first.", isOn: $state.closeTaskOnOutsideClick)
            }
            SettingsCard("Board") {
                SettingsRow("Statuses", hint: "The steps your work moves through, in the order of the board.") {
                    Button("Manage statuses…") { managingStatuses = true }.buttonStyle(.secondaryAction)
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
        }
        .sheet(isPresented: $managingStatuses) { TaskStatusManager(store: store, theme: theme) }
    }
}
