import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// A page for each group of preferences, beside the list of pages.
struct SettingsView: View {
    @Bindable var state: AppState
    let store: Store
    #if FOGLIO_DEV
    @Environment(WorkspaceSession.self) private var workspaces: WorkspaceSession?
    #endif
    @State private var pane: SettingsPane
    @State private var exportStatus: String?
    @State private var copiedSetup: String?
    @State private var copiedReset: Task<Void, Never>?
    @State private var pendingImport: Archive?
    @State private var confirmingImport = false
    @State private var recordingShortcut = false
    private var theme: Theme { state.theme }

    init(state: AppState, store: Store, initialPane: SettingsPane = .appearance) {
        self.state = state; self.store = store
        _pane = State(initialValue: initialPane)
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(pane.title, subtitle: pane.subtitle) {}.overlay(alignment: .bottom) { PageLine() }
            HStack(alignment: .top, spacing: 0) {
                navigation
                Divider().overlay(theme.line)
                ScrollView {
                    page.frame(maxWidth: Theme.scaled(720)).frame(maxWidth: .infinity)
                        .padding(.horizontal, Theme.Size.gutter).padding(.vertical, 24)
                }.id(pane).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.background(theme.page).tint(theme.accentDeep).environment(\.theme, theme)
            .preferredColorScheme(theme.isDark ? .dark : .light)
            #if FOGLIO_DEV
            .onChange(of: workspaces?.settingsRequest) { _, _ in pane = .organizations }
            #endif
            .onChange(of: pane) { _, _ in recordingShortcut = false }
            .onDisappear { copiedReset?.cancel(); recordingShortcut = false }
            .alert("Replace your library?", isPresented: $confirmingImport) {
                Button("Replace library", role: .destructive, action: applyImport)
                Button("Cancel", role: .cancel) { pendingImport = nil }
            } message: {
                Text("This archive contains \(pendingImport?.notes.count ?? 0) notes and \(pendingImport?.tasks.count ?? 0) tasks. Importing replaces your current library. Export a backup first if you want to keep it.")
            }
    }

    private var navigation: some View {
        VStack(spacing: 2) {
            ForEach(SettingsPane.allCases) { item in SideRow(label: item.title, icon: item.symbol, active: pane == item) { pane = item } }
        }
        .padding(8).frame(width: Theme.scaled(190)).accessibilityElement(children: .contain).accessibilityLabel("Settings pages")
    }

    @ViewBuilder private var page: some View {
        switch pane {
        #if FOGLIO_DEV
        case .organizations:
            if let workspaces { OrganizationsPage(session: workspaces) }
        #endif
        case .appearance: AppearanceSettings(state: state)
        case .text: TextSettings(state: state)
        case .workflow: workflowPage
        case .agents: agentsPage
        case .storage: storagePage
        case .shortcuts: shortcutsPage
        }
    }

    private var workflowPage: some View {
        VStack(spacing: 28) {
            SettingsCard("Tasks") {
                SettingsRow("Open tasks in", hint: "New tasks always open in a dialog.") {
                    ThemedDropdown(title: "Open tasks in", theme: theme, value: state.taskPlacement.label, outlined: true,
                                   options: TaskPlacement.allCases.map { place in
                        DropdownOption(place.label, selected: state.taskPlacement == place) { state.taskPlacement = place }
                    })
                }
                SettingsToggle("Close on outside click", hint: "Clicking outside closes the task. Unsaved changes always ask first.", isOn: $state.closeTaskOnOutsideClick)
            }
        }
    }

    private var agentScope: String {
        #if FOGLIO_DEV
        "Agents can only access Personal, even when a team is active."
        #else
        "Agents use your workspace while Foglio is open."
        #endif
    }

    private var agentsPage: some View {
        VStack(spacing: 28) {
            SettingsCard("Access", hint: agentScope) {
                SettingsBlock { HStack(spacing: 8) {
                    Circle().fill(state.agentConnectorEnabled ? theme.accent : theme.muted).frame(width: 7, height: 7)
                    Text(state.agentConnectorStatus).font(Theme.font(.label)).foregroundStyle(theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                } }
                SettingsToggle("Allow connections", hint: "Let your agents read notes, tasks, and connected calendars.", isOn: $state.agentConnectorEnabled)
                SettingsToggle("Allow changes", hint: "Let connected agents create and update workspace items.", isOn: $state.agentConnectorAllowEdits)
                    .disabled(!state.agentConnectorEnabled)
            }
            SettingsCard("Connect an agent", hint: "Copy a setup command or configuration into your agent's MCP settings.") {
                agentSetupRow("Codex", hint: "Run the command in Terminal.", button: "Copy Codex setup", value: AgentConnectorSetup.codexCommand)
                agentSetupRow("Claude Code", hint: "Run the command in Terminal.", button: "Copy Claude Code setup", value: AgentConnectorSetup.claudeCodeCommand)
                agentSetupRow("Claude Desktop", hint: "Add the configuration to your desktop MCP settings.", button: "Copy Claude Desktop config", value: AgentConnectorSetup.claudeConfiguration)
            }
            Label("Connections stay on this Mac. Calendar changes need a writable macOS calendar; calendar URLs and .ics files support reading.", icon: .lock)
                .font(Theme.font(.label)).foregroundStyle(theme.muted).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private func agentSetupRow(_ title: String, hint: String, button: String, value: String) -> some View {
        SettingsRow(title, hint: hint) {
            let copied = copiedSetup == button
            Button { copyAgentSetup(button, value) } label: {
                ZStack {
                    Label("Copy setup", icon: .copy).opacity(copied ? 0 : 1)
                    Label("Copied", icon: .check).opacity(copied ? 1 : 0)
                }
            }.buttonStyle(.flat).modifier(SettingsFocus())
                .font(Theme.font(.label, .medium)).foregroundStyle(theme.accentDeep)
                .padding(.horizontal, 12).padding(.vertical, 8).background(theme.accentSoft)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control)).accessibilityLabel(copied ? "Copied to clipboard" : button)
                .help(copied ? "Copied to clipboard" : button)
        }
    }

    private var storagePage: some View {
        VStack(spacing: 28) {
            SettingsCard("Your library", hint: "Notes are saved as Markdown files you can read anywhere.") {
                SettingsBlock { HStack(spacing: 24) {
                    libraryCount(store.notes.count, label: "Notes")
                    libraryCount(store.tasks.count, label: "Tasks")
                    libraryCount(store.folders.count, label: "Folders")
                    Spacer()
                }
                Text(store.root.path).font(Theme.code(.micro)).foregroundStyle(theme.muted)
                    .textSelection(.enabled).lineLimit(3).help(store.root.path)
                actionButton("Show in Finder", symbol: .folder) { NSWorkspace.shared.open(store.root) } }
            }
            SettingsCard("Export & import", hint: "Keep a portable copy of your workspace.") {
                SettingsRow("Export library", hint: "Save readable Markdown files and a complete Foglio archive, including attachments.") {
                    actionButton("Export…", symbol: .upload, primary: true, action: exportBundle)
                }
                SettingsRow("Import library", hint: "Restore a Foglio archive. This replaces your current library, so export a backup first.") {
                    actionButton("Import…", symbol: .download, action: importBundle)
                }
                if let exportStatus {
                    SettingsBlock { Text(exportStatus).font(Theme.font(.label)).foregroundStyle(theme.text).textSelection(.enabled) }
                }
            }
        }
    }
    private func libraryCount(_ count: Int, label: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(count.formatted()).font(Theme.font(.title, .semibold)).foregroundStyle(theme.text)
            Text(label).font(Theme.font(.caption)).foregroundStyle(theme.muted)
        }
    }

    private var shortcutsPage: some View {
        VStack(spacing: 28) {
            SettingsCard("New note shortcut", hint: "Works from anywhere while Foglio is running.") {
                SettingsRow("Create a new note", hint: "Click the shortcut, then press your preferred keys. Include Command, Control, or Option. Press Esc to cancel.") {
                    Button {
                        recordingShortcut.toggle()
                    } label: {
                        ShortcutLabel(recordingShortcut ? "Press shortcut…" : state.newNoteShortcut.display)
                            .font(Theme.code(.caption)).foregroundStyle(theme.accentDeep)
                            .padding(.horizontal, 12).padding(.vertical, 9)
                            .background(recordingShortcut ? theme.accentSoft : theme.field)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control))
                            .overlay { RoundedRectangle(cornerRadius: Theme.Radius.control).stroke(recordingShortcut ? theme.accentDeep : theme.line, lineWidth: 1) }
                    }.buttonStyle(.flat).modifier(SettingsFocus())
                        .accessibilityLabel("Change new note shortcut")
                        .accessibilityValue(recordingShortcut ? "Recording. Press a key combination or Escape to cancel." : state.newNoteShortcut.display)
                }
                if recordingShortcut {
                    ShortcutEventRecorder(onShortcut: { shortcut in
                        if state.setNewNoteShortcut(shortcut) { recordingShortcut = false }
                    }, onCancel: { recordingShortcut = false })
                        .frame(width: 0, height: 0).accessibilityHidden(true)
                }
                SettingsBlock { if let error = state.newNoteShortcutError {
                    Text(error).font(Theme.font(.label)).foregroundStyle(theme.clay)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button {
                    recordingShortcut = false
                    state.setNewNoteShortcut(.newNote)
                } label: { HStack(spacing: 4) { Text("Reset to"); ShortcutLabel("⇧⌘N") } }.buttonStyle(.flat).modifier(SettingsFocus())
                    .font(Theme.font(.label)).foregroundStyle(theme.accentDeep) }
            }
            shortcutCard("From anywhere", rows: [
                ("New note", state.newNoteShortcut.display),
                ("Open Quick notes", "⇧⌘Space"),
                ("Open tasks", "⇧⌘T")
            ])
            shortcutCard("In Foglio", rows: [
                ("New note", "⌘N"),
                ("Search everything", "⌘K or ⇧⌘F"),
                ("Filter the current page", "⌘F"),
                ("Go to a page", "⌘1 to ⌘4"),
                ("Show or hide the sidebar", "⌃⌘S"),
                ("Insert link while writing a note", "⌘K"),
                ("Open settings", "⌘,"),
                ("Save task changes", "⇧⌘Return"),
                ("Minimize window", "⌘M"),
                ("Cancel or close the window", "Esc")
            ])
        }
    }
    private func shortcutCard(_ title: String, rows: [(String, String)]) -> some View {
        SettingsCard(title) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                SettingsRow(row.0) {
                    ShortcutLabel(row.1).font(Theme.code(.caption)).foregroundStyle(theme.accentDeep)
                        .padding(.horizontal, 10).padding(.vertical, 6).background(theme.field)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small))
                }
            }
        }
    }

    private func actionButton(_ title: String, symbol: Glyph, primary: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, icon: symbol).font(Theme.font(.label, .medium))
                .foregroundStyle(primary ? theme.onAccent : theme.text)
                .padding(.horizontal, 12).padding(.vertical, 8).background(primary ? theme.accent : theme.field)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control))
        }.buttonStyle(.flat).modifier(SettingsFocus())
    }
    private func copyAgentSetup(_ title: String, _ value: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        Motion.perform(Motion.fade) { copiedSetup = title }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: "Copied to clipboard", .priority: NSAccessibilityPriorityLevel.high.rawValue])
        copiedReset?.cancel()
        copiedReset = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            Motion.perform(Motion.fade) { copiedSetup = nil }
        }
    }

    private func exportBundle() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Export here"
        panel.message = "Choose where to write the Foglio export folder."
        guard panel.runModal() == .OK, let parent = panel.url else { return }

        do {
            let root = try Exporter.export(Exporter.archive(from: store), to: parent)
            exportStatus = "Exported to \(root.lastPathComponent)"
        } catch {
            exportStatus = "Export failed: \(error.localizedDescription)"
        }
    }

    private func importBundle() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = true
        panel.allowedContentTypes = [.json]; panel.prompt = "Import"
        panel.message = "Choose a Foglio export folder or its foglio-archive.json."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            pendingImport = try Exporter.importArchive(from: url)
            confirmingImport = true
        } catch { exportStatus = "Import failed: \(error.localizedDescription)" }
    }
    private func applyImport() {
        guard let archive = pendingImport else { return }
        store.clearPersistenceError()
        store.replaceAll(with: archive)
        state.activeNoteId = nil; state.folderFilter = nil; state.search = ""; state.endNoteSelection()
        exportStatus = store.persistenceError.map { "Import failed: " + $0 }
            ?? "Imported \(archive.notes.count) notes and \(archive.tasks.count) tasks"
        pendingImport = nil
    }
}
