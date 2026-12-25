import SwiftUI
import AppKit

/// Which agents may connect, and how to set them up.
struct AgentSettings: View {
    @Bindable var state: AppState
    @State private var copied: String?
    @State private var copies = 0
    @Environment(\.theme) private var theme

    private var scope: String {
        #if FOGLIO_DEV
        "Agents can only access Personal, even when a team is active."
        #else
        "Agents use your workspace while Foglio is open."
        #endif
    }

    private var statusColor: Color {
        switch state.agentConnectorStatus {
        case .off: theme.muted
        case .connected: theme.done
        case .failed: theme.attention
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            SettingsCard("Access", hint: scope) {
                SettingsRow("Status") {
                    HStack(spacing: 7) {
                        Circle().fill(statusColor).frame(width: 7, height: 7)
                        Text(state.agentConnectorStatus.label).font(Theme.font(.label)).foregroundStyle(theme.text)
                    }.accessibilityElement(children: .combine)
                }
                SettingsToggle("Allow connections", hint: "Agents can read notes, tasks and connected calendars.", isOn: $state.agentConnectorEnabled)
                SettingsToggle("Allow changes", hint: "Agents can also create and update them.", isOn: $state.agentConnectorAllowEdits)
                    .disabled(!state.agentConnectorEnabled)
            }
            SettingsCard("Connect an agent", hint: "Copy the setup for the agent you use.") {
                setup("Codex", hint: "Run the command in Terminal.", value: AgentConnectorSetup.codexCommand)
                setup("Claude Code", hint: "Run the command in Terminal.", value: AgentConnectorSetup.claudeCodeCommand)
                setup("Claude Desktop", hint: "Add the configuration to its MCP settings.", value: AgentConnectorSetup.claudeConfiguration)
            }
            Label("Connections stay on this Mac. Calendar changes need a writable macOS calendar; calendar URLs and .ics files support reading.", icon: .lock)
                .font(Theme.font(.label)).foregroundStyle(theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        .task(id: copies) {
            guard copied != nil else { return }
            try? await Task.sleep(for: .seconds(1.6))
            if !Task.isCancelled { Motion.perform(Motion.fade) { copied = nil } }
        }
    }

    /// Both labels are laid out, so the button keeps its width.
    private func setup(_ agent: String, hint: String, value: String) -> some View {
        SettingsRow(agent, hint: hint) {
            let done = copied == agent
            Button { copy(value, for: agent) } label: {
                ZStack {
                    Label("Copy setup", icon: .copy).opacity(done ? 0 : 1)
                    Label("Copied", icon: .check).opacity(done ? 1 : 0)
                }
            }.buttonStyle(.secondaryAction).accessibilityLabel(done ? "Copied to clipboard" : "Copy \(agent) setup")
        }
    }

    private func copy(_ value: String, for agent: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        Motion.perform(Motion.fade) { copied = agent }
        copies += 1
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: "Copied to clipboard", .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
}
