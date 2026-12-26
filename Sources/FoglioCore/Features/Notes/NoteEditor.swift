import SwiftUI
import AppKit

struct NoteEditor: View {
    @Bindable var state: AppState
    let store: Store
    let note: Note
    let onDelete: () -> Void

    @State private var controller = NoteEditorController()
    @FocusState private var titleFocused: Bool
    @State private var width: CGFloat = 0
    private var inset: CGFloat { max(Appearance.current.noteInset(in: width), width >= Theme.scaled(600) ? 40 : 24) }
    private var theme: Theme { state.theme }

    /// The title takes the caret in a task, because an editor that goes away
    /// hands its focus to the first field of the page.
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if state.sourceMode {
                toolbar
                ScrollView {
                    RawTextEditor(
                        text: bodyBinding, font: Typo.noteCodeNSFont(), textColor: NSColor(theme.text),
                        allowsNewlines: true, lineSpacing: Appearance.current.noteLineSpacing, caretAtEnd: false, minHeight: 420,
                        escapeResignsFocus: true, onEnter: {}, onBackspaceWhenEmpty: {},
                        onEscape: { store.flushPendingSaves() }, onBlur: { store.flushPendingSaves() },
                        onFocus: { store.setEditing(.text, of: note.id, $0) }
                    )
                    .padding(.horizontal, inset).padding(.vertical, 20)
                }
            } else {
                RichTextEditor(id: note.id, markdown: bodyBinding, controller: controller,
                               theme: theme, baseURL: store.root,
                               requestFocus: startsWriting && !isEmpty,
                               inset: inset, showsHistory: false, toolbarBelow: true,
                               onBlur: { store.flushPendingSaves() },
                               onFocus: { store.setEditing(.text, of: note.id, $0) })
            }
        }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width = $0 }
        .background(theme.page)
        .task { if startsWriting && isEmpty { titleFocused = true } }
        .onChange(of: titleFocused) { _, focused in store.setEditing(.title, of: note.id, focused) }
        .onDisappear {
            store.flushPendingSaves()
            store.stopEditing(note.id)
        }
        .onChange(of: state.sourceMode) { _, _ in store.flushPendingSaves() }
    }

    private var isOnlyHere: Bool { store.teamNotes.onlyHere.contains(note.id) }

    private var isEmpty: Bool { note.title.isEmpty && note.body.isEmpty }

    /// Not when the note is only shown in place of one that was filtered out,
    /// or the caret would leave the filter field and type into this note.
    private var startsWriting: Bool { state.activeBlock != nil && state.activeNoteId == note.id }

    private var bodyBinding: Binding<String> {
        Binding(get: { store.note(id: note.id)?.body ?? note.body },
                set: { store.updateNoteBody(id: note.id, body: $0) })
    }

    private var titleBinding: Binding<String> {
        Binding(get: { store.note(id: note.id)?.title ?? note.title },
                set: { title in
                    guard var current = store.note(id: note.id) else { return }
                    current.title = title
                    store.upsert(current, debounced: true)
                })
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            details
            TextField("Untitled note", text: titleBinding, axis: .vertical)
                .textFieldStyle(.plain).font(Theme.font(.display, .semibold))
                .foregroundStyle(theme.text).lineLimit(1...3)
                .focused($titleFocused)
                .onSubmit { controller.textView?.window?.makeFirstResponder(controller.textView) }
        }
        .padding(.horizontal, inset).padding(.top, 10)
    }

    /// Where the note belongs, when it was edited, and what can be done with it.
    /// The buttons reach into the margin, so their icons line up with the text.
    private var details: some View {
        HStack(spacing: 2) {
            ThemedDropdown(title: "Move to folder", theme: theme, value: note.folder.label, symbol: .folder, options: store.folders.map { folder in
                DropdownOption(folder.label, selected: folder == note.folder) { store.move(noteIds: [note.id], to: folder) }
            }).fixedSize()
            linkedTask
            if isOnlyHere {
                Label("Only on this Mac", icon: .lock).font(Theme.font(.label, .medium)).foregroundStyle(theme.muted).lineLimit(1).padding(.horizontal, 8)
            }
            Spacer(minLength: 8)
            if width >= Theme.scaled(520) {
                Text("Edited \(Relative.label(for: note.updatedAt))")
                    .font(Theme.font(.caption)).monospacedDigit().foregroundStyle(theme.muted).fixedSize().padding(.trailing, 6)
            }
            if !state.sourceMode { HistoryButtons(controller: controller, theme: theme) }
            options
        }.padding(.horizontal, -8)
    }

    /// Opens the linked task, or offers one to link; a narrow editor leaves that
    /// to the options menu. An older library can link to something that is no
    /// longer a task.
    @ViewBuilder private var linkedTask: some View {
        if let pin = note.pin {
            if let task = store.tasks.first(where: { $0.label == pin }) {
                Button { state.openTask(task) } label: {
                    HStack(spacing: 7) {
                        Image(nsImage: task.kind.image).accessibilityHidden(true)
                        Text(task.ticketID).monospacedDigit().foregroundStyle(theme.muted).fixedSize()
                        Text(task.label).foregroundStyle(theme.text)
                    }
                    .font(Theme.font(.label, .medium)).lineLimit(1)
                    .padding(.horizontal, 8).frame(height: Theme.Size.control)
                    .hoverHighlight(theme, cornerRadius: Theme.Radius.control)
                }.buttonStyle(.flat).help("Open \(task.label)").accessibilityLabel("Linked task \(task.ticketID), \(task.label)")
            } else {
                Label(pin, icon: .link).font(Theme.font(.label, .medium)).foregroundStyle(theme.muted).lineLimit(1).padding(.horizontal, 8)
            }
        } else if !store.pinTargets.isEmpty, width >= Theme.scaled(420) {
            ThemedDropdown(title: "Link a task", theme: theme, value: "Link a task", symbol: .link, placeholder: true, search: "Find a task",
                           options: store.pinTargets.map { target in DropdownOption(target) { setPin(target) } }).fixedSize()
        }
    }

    private var toolbar: some View {
        HStack {
            Text("Editing as Markdown").font(Theme.font(.label)).foregroundStyle(theme.muted)
            Spacer()
            Button("Done") { state.sourceMode = false }.buttonStyle(.secondaryAction)
        }
        .padding(.horizontal, inset).padding(.vertical, 8)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.lineSoft).frame(height: 1) }
    }

    private var options: some View {
        ThemedDropdown(title: "Note options", theme: theme, symbol: .ellipsis, options: [
            DropdownOption(state.sourceMode ? "Return to writing" : "Edit as Markdown", .code) { state.sourceMode.toggle() },
            .submenu("Linked task", [DropdownOption("None", selected: note.pin == nil) { setPin(nil) }] + store.pinTargets.map { target in
                DropdownOption(target, selected: note.pin == target) { setPin(target) }
            }, symbol: .link),
            DropdownOption("Add checklist items to Tasks", .listChecks, enabled: checklist.contains { block in
                if case .todo(let text, false) = block { return !text.isEmpty && !store.hasTask(labelled: text) }
                return false
            }) { addChecklistTasks() }
        ] + (isOnlyHere ? [DropdownOption("Share with the team", .users) { store.shareNotes([note.id]) }] : []) + [
            .divider,
            DropdownOption("Delete note…", .trash, action: onDelete)
        ])
    }

    private func setPin(_ pin: String?) {
        guard var current = store.note(id: note.id) else { return }
        current.pin = pin
        store.upsert(current)
    }

    /// Nested items count too, although a parsed note keeps them as text.
    private var checklist: [Block] {
        note.blocks.flatMap { block -> [Block] in
            if case .paragraph(let text) = block { Markdown.parse(text.trimmingCharacters(in: .whitespaces)) } else { [block] }
        }
    }

    private func addChecklistTasks() {
        for block in checklist {
            guard case .todo(let text, false) = block, !text.isEmpty, !store.hasTask(labelled: text) else { continue }
            store.addTask(TaskItem(label: text, lane: store.defaultLane,
                                  meta: "From \(note.displayTitle)"))
        }
    }
}
