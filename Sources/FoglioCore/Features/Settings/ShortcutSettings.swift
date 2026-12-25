import SwiftUI

/// Every shortcut in the app. The global one for a new note can be changed.
/// Its recorder is mounted outside the rows, which rebuild their control when they reflow.
struct ShortcutSettings: View {
    @Bindable var state: AppState
    @State private var recording = false
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 28) {
            SettingsCard("From anywhere", hint: "These work in every app while Foglio is running.") {
                SettingsRow("New note", hint: recording ? "Press the new keys with Command, Control or Option. Esc cancels." : "Click the shortcut to change it.") {
                    HStack(spacing: 4) {
                        if state.newNoteShortcut != .newNote {
                            Button { recording = false; state.setNewNoteShortcut(.newNote) } label: {
                                GlyphIcon(.undo).foregroundStyle(theme.muted).iconButtonFrame().hoverHighlight(theme, cornerRadius: Theme.Radius.control)
                            }.buttonStyle(.flat).help("Reset to ⇧⌘N").accessibilityLabel("Reset to Shift Command N")
                        }
                        recorder
                    }
                }
                if let error = state.newNoteShortcutError {
                    SettingsBlock { Text(error).font(Theme.font(.label)).foregroundStyle(theme.attention).fixedSize(horizontal: false, vertical: true) }
                }
                row("Quick notes", "⇧⌘Space")
                row("Tasks", "⇧⌘T")
            }
            SettingsCard("In Foglio") {
                row("Search everything", "⌘K", "⇧⌘F")
                row("Filter the current page", "⌘F")
                row("Today, Tasks, Notes and Calendar", "⌘1", "⌘2", "⌘3", "⌘4")
                row("New note", "⌘N")
                row("Save task changes", "⇧⌘Return")
                row("Show or hide the sidebar", "⌃⌘S")
                row("Settings", "⌘,")
                row("Minimize the window", "⌘M")
                row("Cancel, or close the window", "Esc")
            }
            SettingsCard("While writing", hint: "Hover over a tool above the text to see its shortcut.") {
                row("Insert a link", "⌘K")
                row("Find in the note", "⌘F")
                row("Checklist", "⇧⌘7")
                row("Code block", "⇧⌘\\")
                row("Undo and redo", "⌘Z", "⇧⌘Z")
            }
        }
        .background {
            if recording {
                ShortcutEventRecorder(onShortcut: { if state.setNewNoteShortcut($0) { recording = false } }, onCancel: { recording = false })
                    .frame(width: 0, height: 0).accessibilityHidden(true)
            }
        }
    }

    private var recorder: some View {
        Button { recording.toggle() } label: {
            ShortcutLabel(recording ? "Press keys…" : state.newNoteShortcut.display).font(Theme.font(.label, .medium))
                .foregroundStyle(recording ? theme.accentDeep : theme.text)
                .padding(.horizontal, 11).frame(height: Theme.Size.control)
                .background(recording ? theme.accentSoft : .clear, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
                .overlay { RoundedRectangle(cornerRadius: Theme.Radius.control).strokeBorder(recording ? theme.accentDeep : theme.line) }
                .hoverHighlight(theme, cornerRadius: Theme.Radius.control, active: !recording)
        }
        .buttonStyle(.flat).modifier(SettingsFocus())
        .accessibilityLabel("Change new note shortcut")
        .accessibilityValue(recording ? "Recording. Press a key combination or Escape to cancel." : state.newNoteShortcut.display)
    }

    private func row(_ title: String, _ shortcuts: String...) -> some View {
        SettingsRow(title) {
            HStack(spacing: 5) {
                ForEach(shortcuts, id: \.self) { shortcut in
                    ShortcutLabel(shortcut).font(Theme.font(.label, .medium)).foregroundStyle(theme.muted)
                        .padding(.horizontal, 7).frame(height: Theme.scaled(22))
                        .background(theme.selected, in: RoundedRectangle(cornerRadius: Theme.Radius.small))
                }
            }
        }
    }
}
