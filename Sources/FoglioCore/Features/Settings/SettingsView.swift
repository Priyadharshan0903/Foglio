import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// A focused page for each preference group, with navigation that stays visible.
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
        HStack(alignment: .top, spacing: 0) {
            navigation
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(pane.title).font(Theme.font(.title, .medium)).foregroundStyle(theme.text)
                            .accessibilityAddTraits(.isHeader)
                        Text(pane.subtitle).font(Theme.font(.body)).foregroundStyle(theme.muted)
                    }
                    page
                }.frame(maxWidth: 780, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(32)
            }.id(pane).frame(maxWidth: .infinity, maxHeight: .infinity)
        }.background(theme.page).tint(theme.accentDeep)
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
        VStack(alignment: .leading, spacing: 2) {
            ForEach(SettingsPane.allCases) { item in
                let selected = pane == item
                Button { pane = item } label: {
                    HStack(spacing: 10) {
                        GlyphIcon(item.symbol).frame(width: Theme.scaled(18))
                        Text(item.title).font(Theme.font(.label, selected ? .semibold : .regular))
                        Spacer(minLength: 0)
                    }.foregroundStyle(selected ? theme.accentDeep : theme.muted)
                        .padding(.horizontal, 12).frame(height: Theme.Size.row)
                        .background(selected ? theme.accentSoft : .clear)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control))
                        .hoverHighlight(theme, cornerRadius: Theme.Radius.control, active: !selected)
                }.buttonStyle(.flat).modifier(SettingsFocus(theme: theme))
                    .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer()
            HStack(spacing: 8) {
                GlyphIcon(.circleCheck).foregroundStyle(theme.accentDeep)
                Text("Preferences save automatically").font(Theme.font(.micro)).foregroundStyle(theme.muted)
            }.padding(12).padding(.bottom, 10)
        }.padding(.horizontal, 12).padding(.top, 16).frame(width: Theme.scaled(208)).frame(maxHeight: .infinity)
            .overlay(alignment: .trailing) { Rectangle().fill(theme.line).frame(width: 1) }
    }

    @ViewBuilder private var page: some View {
        switch pane {
        #if FOGLIO_DEV
        case .organizations:
            if let workspaces { OrganizationsPage(session: workspaces) }
        case .integrations:
            if let workspaces { IntegrationsPage(session: workspaces) }
        #endif
        case .appearance: appearancePage
        case .text: TextSettings(state: state)
        case .workflow: workflowPage
        case .agents: agentsPage
        case .storage: storagePage
        case .shortcuts: shortcutsPage
        }
    }

    private var appearancePage: some View {
        VStack(spacing: 20) {
            SettingsCard("Theme", theme: theme) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 12)], spacing: 12) {
                    ForEach(ThemeMode.allCases) { themeSwatch($0) }
                }.accessibilityElement(children: .contain).accessibilityLabel("Theme")
            }
            SettingsCard("Accent color", hint: "Used for main actions, links and the current date.", theme: theme) {
                HStack(spacing: 10) {
                    ForEach(AccentColor.allCases) { accentSwatch($0) }
                    ColorPicker("Custom accent", selection: Binding { theme.accent } set: {
                        if Shade.hex($0) != Shade.hex(theme.accent) { state.appearance.customAccent = Shade.hex($0) }
                    },
                                supportsOpacity: false).labelsHidden().help("Choose any color")
                    Spacer(minLength: 12)
                    Text(state.appearance.customAccent == nil ? state.accent.label : "Custom").font(Theme.font(.label)).foregroundStyle(theme.muted)
                }.accessibilityElement(children: .contain).accessibilityLabel("Accent color")
            }
            StyleSettings(state: state)
        }
        .motion(Motion.fade, value: state.accent)
    }

    private func accentSwatch(_ accent: AccentColor) -> some View {
        let selected = state.accent == accent && state.appearance.customAccent == nil
        let palette = state.themeMode.theme(accent: accent)
        return Button { state.accent = accent; state.appearance.customAccent = nil } label: {
            Circle().fill(palette.accent).frame(width: 24, height: 24)
                .overlay {
                    if selected { GlyphIcon(.check, .small).foregroundStyle(palette.onAccent) }
                }
                .padding(4).overlay { Circle().strokeBorder(selected ? palette.accentDeep : .clear, lineWidth: 1.5) }
                .contentShape(Circle())
        }.buttonStyle(.flat).modifier(SettingsFocus(theme: theme)).help(accent.label)
            .accessibilityLabel(accent.label).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func themeSwatch(_ mode: ThemeMode) -> some View {
        let palette = state.theme(for: mode)
        let selected = state.themeMode == mode
        return Button { state.themeMode = mode } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 0) {
                    VStack(spacing: 7) {
                        Circle().fill(palette.accent).frame(width: 6, height: 6)
                        RoundedRectangle(cornerRadius: 2).fill(palette.muted.opacity(0.5)).frame(width: 13, height: 3)
                        RoundedRectangle(cornerRadius: 2).fill(palette.muted.opacity(0.3)).frame(width: 13, height: 3)
                        Spacer(minLength: 0)
                    }.padding(.vertical, 12).frame(width: 28).background(palette.field)
                    VStack(alignment: .leading, spacing: 7) {
                        bar(palette.text, width: 44)
                        bar(palette.muted.opacity(0.7), width: 58)
                        HStack(spacing: 5) {
                            Circle().stroke(palette.accentDeep, lineWidth: 1).frame(width: 7, height: 7)
                            bar(palette.muted, width: 35)
                        }
                        RoundedRectangle(cornerRadius: 3).fill(palette.accent).frame(width: 30, height: 8)
                    }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: 78).background(palette.surface).clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control))
                HStack {
                    Text(mode.label).font(Theme.font(.caption, selected ? .semibold : .regular)).lineLimit(1)
                    Spacer(minLength: 2)
                    GlyphIcon(.circleCheck).foregroundStyle(theme.accentDeep)
                        .opacity(selected ? 1 : 0)
                }.foregroundStyle(theme.text)
            }.padding(9).background(selected ? theme.accentSoft.opacity(0.6) : theme.field)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card))
                .overlay { RoundedRectangle(cornerRadius: Theme.Radius.card).stroke(selected ? theme.accentDeep : theme.line, lineWidth: selected ? 1.5 : 1) }
        }.buttonStyle(.flat).modifier(SettingsFocus(theme: theme))
            .accessibilityLabel(mode.label).accessibilityAddTraits(selected ? .isSelected : [])
    }
    private func bar(_ color: Color, width: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 2).fill(color).frame(width: width, height: 3)
    }

    private var workflowPage: some View {
        VStack(spacing: 20) {
            SettingsCard("Tasks", theme: theme) {
                SettingsRow("Open tasks in", hint: "New tasks always open in a dialog.", theme: theme) {
                    ThemedDropdown(title: "Open tasks in", theme: theme, value: state.taskPlacement.label, outlined: true,
                                   options: TaskPlacement.allCases.map { place in
                        DropdownOption(place.label, selected: state.taskPlacement == place) { state.taskPlacement = place }
                    })
                }
                SettingsRow("Close on outside click", hint: "Close the task editor when clicking outside. Unsaved changes always ask for confirmation.", theme: theme) {
                    Toggle("Close task on outside click", isOn: $state.closeTaskOnOutsideClick).labelsHidden().toggleStyle(SettingsSwitch(theme: theme))
                }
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
        VStack(spacing: 20) {
            SettingsCard("Access", hint: agentScope, theme: theme) {
                HStack(spacing: 8) {
                    Circle().fill(state.agentConnectorEnabled ? theme.accent : theme.muted).frame(width: 7, height: 7)
                    Text(state.agentConnectorStatus).font(Theme.font(.label)).foregroundStyle(theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }.padding(10).frame(maxWidth: .infinity, alignment: .leading).background(theme.field)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control))
                SettingsRow("Allow connections", hint: "Let your agents read notes, tasks, and connected calendars.", theme: theme) {
                    Toggle("Allow agents to connect", isOn: $state.agentConnectorEnabled).labelsHidden().toggleStyle(SettingsSwitch(theme: theme))
                }
                separator
                SettingsRow("Allow changes", hint: "Let connected agents create and update workspace items.", theme: theme) {
                    Toggle("Allow agents to make changes", isOn: $state.agentConnectorAllowEdits).labelsHidden()
                        .toggleStyle(SettingsSwitch(theme: theme)).disabled(!state.agentConnectorEnabled)
                }
            }
            SettingsCard("Connect an agent", hint: "Copy a setup command or configuration into your agent's MCP settings.", theme: theme) {
                agentSetupRow("Codex", hint: "Run the command in Terminal.", button: "Copy Codex setup", value: AgentConnectorSetup.codexCommand)
                separator
                agentSetupRow("Claude Code", hint: "Run the command in Terminal.", button: "Copy Claude Code setup", value: AgentConnectorSetup.claudeCodeCommand)
                separator
                agentSetupRow("Claude Desktop", hint: "Add the configuration to your desktop MCP settings.", button: "Copy Claude Desktop config", value: AgentConnectorSetup.claudeConfiguration)
            }
            Label("Connections stay on this Mac. Calendar changes need a writable macOS calendar; calendar URLs and .ics files support reading.", icon: .lock)
                .font(Theme.font(.label)).foregroundStyle(theme.muted).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private func agentSetupRow(_ title: String, hint: String, button: String, value: String) -> some View {
        SettingsRow(title, hint: hint, theme: theme) {
            let copied = copiedSetup == button
            Button { copyAgentSetup(button, value) } label: {
                ZStack {
                    Label("Copy setup", icon: .copy).opacity(copied ? 0 : 1)
                    Label("Copied", icon: .check).opacity(copied ? 1 : 0)
                }
            }.buttonStyle(.flat).modifier(SettingsFocus(theme: theme))
                .font(Theme.font(.label, .medium)).foregroundStyle(theme.accentDeep)
                .padding(.horizontal, 12).padding(.vertical, 8).background(theme.accentSoft)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control)).accessibilityLabel(copied ? "Copied to clipboard" : button)
                .help(copied ? "Copied to clipboard" : button)
        }
    }

    private var storagePage: some View {
        VStack(spacing: 20) {
            SettingsCard("Your library", hint: "Notes are saved as Markdown files you can read anywhere.", theme: theme) {
                HStack(spacing: 24) {
                    libraryCount(store.notes.count, label: "Notes")
                    libraryCount(store.tasks.count, label: "Tasks")
                    libraryCount(store.folders.count, label: "Folders")
                    Spacer()
                }
                separator
                Text(store.root.path).font(Theme.code(.micro)).foregroundStyle(theme.muted)
                    .textSelection(.enabled).lineLimit(3).help(store.root.path)
                actionButton("Show in Finder", symbol: .folder) { NSWorkspace.shared.open(store.root) }
            }
            SettingsCard("Export & import", hint: "Keep a portable copy of your workspace.", theme: theme) {
                SettingsRow("Export library", hint: "Save readable Markdown files and a complete Foglio archive, including attachments.", theme: theme) {
                    actionButton("Export…", symbol: .upload, primary: true, action: exportBundle)
                }
                separator
                SettingsRow("Import library", hint: "Restore a Foglio archive. This replaces your current library, so export a backup first.", theme: theme) {
                    actionButton("Import…", symbol: .download, action: importBundle)
                }
                if let exportStatus {
                    Text(exportStatus).font(Theme.font(.label)).foregroundStyle(theme.text)
                        .textSelection(.enabled).padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(theme.field).clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control))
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
        VStack(spacing: 20) {
            SettingsCard("New note shortcut", hint: "Works from anywhere while Foglio is running.", theme: theme) {
                SettingsRow("Create a new note", hint: "Click the shortcut, then press your preferred keys. Include Command, Control, or Option. Press Esc to cancel.", theme: theme) {
                    Button {
                        recordingShortcut.toggle()
                    } label: {
                        ShortcutLabel(recordingShortcut ? "Press shortcut…" : state.newNoteShortcut.display)
                            .font(Theme.code(.caption)).foregroundStyle(theme.accentDeep)
                            .padding(.horizontal, 12).padding(.vertical, 9)
                            .background(recordingShortcut ? theme.accentSoft : theme.field)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control))
                            .overlay { RoundedRectangle(cornerRadius: Theme.Radius.control).stroke(recordingShortcut ? theme.accentDeep : theme.line, lineWidth: 1) }
                    }.buttonStyle(.flat).modifier(SettingsFocus(theme: theme))
                        .accessibilityLabel("Change new note shortcut")
                        .accessibilityValue(recordingShortcut ? "Recording. Press a key combination or Escape to cancel." : state.newNoteShortcut.display)
                }
                if recordingShortcut {
                    ShortcutEventRecorder(onShortcut: { shortcut in
                        if state.setNewNoteShortcut(shortcut) { recordingShortcut = false }
                    }, onCancel: { recordingShortcut = false })
                        .frame(width: 0, height: 0).accessibilityHidden(true)
                }
                if let error = state.newNoteShortcutError {
                    Text(error).font(Theme.font(.label)).foregroundStyle(theme.clay)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button {
                    recordingShortcut = false
                    state.setNewNoteShortcut(.newNote)
                } label: { HStack(spacing: 4) { Text("Reset to"); ShortcutLabel("⇧⌘N") } }.buttonStyle(.flat).modifier(SettingsFocus(theme: theme))
                    .font(Theme.font(.label)).foregroundStyle(theme.accentDeep)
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
        SettingsCard(title, theme: theme) {
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    HStack(spacing: 20) {
                        Text(row.0).font(Theme.font(.label)).foregroundStyle(theme.text)
                        Spacer()
                        ShortcutLabel(row.1).font(Theme.code(.caption)).foregroundStyle(theme.accentDeep)
                            .padding(.horizontal, 10).padding(.vertical, 6).background(theme.field)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small))
                    }.padding(.vertical, 10)
                    if index < rows.count - 1 { separator }
                }
            }
        }
    }

    private var separator: some View { Rectangle().fill(theme.lineSoft).frame(height: 1) }
    private func actionButton(_ title: String, symbol: Glyph, primary: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, icon: symbol).font(Theme.font(.label, .medium))
                .foregroundStyle(primary ? theme.onAccent : theme.text)
                .padding(.horizontal, 12).padding(.vertical, 8).background(primary ? theme.accent : theme.field)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control))
        }.buttonStyle(.flat).modifier(SettingsFocus(theme: theme))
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
