import SwiftUI

/// Folders, the notes in the selected one, and the open note.
struct NotesView: View {
    @Bindable var state: AppState
    let store: Store

    /// The notes a delete has been asked for but not yet confirmed.
    ///
    /// Still confirmed, though deleting is no longer destructive: it moves the
    /// note to the trash, where it keeps for ten days. The dialog stays
    /// because a note vanishing from the list is a surprise worth one click,
    /// not because it can't be undone. One list rather than one note, because
    /// the same dialog confirms a whole selection.
    @State private var pendingDeletion: [Note] = []
    @State private var showFolders = false

    /// The folder currently being named, or renamed — see `FolderEdit`.
    @State private var folderEdit: FolderEdit?
    @FocusState private var folderFieldFocused: Bool

    private var theme: Theme { state.theme }

    private var query: String {
        state.search.trimmingCharacters(in: .whitespaces)
    }

    /// Newest first, as the groups in the list are by date.
    private var visibleNotes: [Note] {
        store.notes
            .filter { (state.folderFilter == nil || $0.folder == state.folderFilter) && $0.matches(query) }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    private var activeNote: Note? {
        if let id = state.activeNoteId, let found = visibleNotes.first(where: { $0.id == id }) { return found }
        return visibleNotes.first
    }

    var body: some View {
        if state.showingDeletedNotes {
            TrashView(state: state, store: store)
        } else {
            activeNotes
        }
    }

    private var activeNotes: some View {
        VStack(spacing: 0) {
            header
            HStack(spacing: 0) {
                if showFolders {
                    folderPane
                    Divider().overlay(theme.line)
                }
                if visibleNotes.isEmpty { emptyPage } else {
                    NoteList(state: state, notes: visibleNotes, activeID: activeNote?.id, folders: store.folders,
                             onMove: { store.move(noteIds: $0, to: $1) }, onDelete: { pendingDeletion = $0 })
                        .frame(width: Theme.scaled(272))
                    Divider().overlay(theme.line)
                    editorPane
                }
            }
        }
        .background(theme.page).environment(\.theme, theme)
        .onChange(of: state.folderFilter) { _, _ in reconcileSelection() }
        .onChange(of: state.search) { _, _ in
            state.endNoteSelection()
            reconcileSelection()
        }
        .onChange(of: store.notes.map(\.id)) { _, _ in reconcileSelection() }
        .onChange(of: visibleNotes.map(\.id)) { _, ids in pruneNoteSelection(to: ids) }
        .confirmationDialog(
            deletionTitle,
            isPresented: Binding(get: { !pendingDeletion.isEmpty }, set: { if !$0 { pendingDeletion = [] } }),
            titleVisibility: .visible
        ) {
            Button(
                pendingDeletion.count == 1 ? "Delete Note" : "Delete \(pendingDeletion.count) Notes",
                role: .destructive
            ) {
                confirmDeletion()
            }
            Button("Cancel", role: .cancel) { pendingDeletion = [] }
        } message: {
            Text("You can restore deleted notes from Recently deleted for \(Store.trashRetentionDays) days.")
        }
    }

    // MARK: - Deleting

    private var deletionTitle: String {
        guard let first = pendingDeletion.first else { return "" }
        if pendingDeletion.count == 1 {
            return "Delete “\(first.displayTitle)”?"
        }
        return "Delete \(pendingDeletion.count) notes?"
    }

    private func reconcileSelection() {
        if !visibleNotes.contains(where: { $0.id == state.activeNoteId }) {
            state.activeNoteId = visibleNotes.first?.id
            state.activeBlock = nil
        }
    }

    /// A move, drop or connector write can take ticked notes out of the list.
    /// Selection mode ends when none of them are left.
    private func pruneNoteSelection(to visible: [UUID]) {
        let remaining = state.noteSelection.intersection(visible)
        guard remaining != state.noteSelection else { return }
        state.noteSelection = remaining
        if remaining.isEmpty { state.selectingNotes = false }
    }

    private func confirmDeletion() {
        let ids = Set(pendingDeletion.map(\.id))

        // Selection is handed to a survivor *before* the notes go, so the
        // editor lands somewhere deliberate rather than falling back to
        // whatever happens to top the list.
        state.activeNoteId = Self.survivor(after: ids, in: visibleNotes, current: state.activeNoteId)
        state.activeBlock = nil
        store.trashNotes(ids: ids)

        state.noteSelection.subtract(ids)
        if state.noteSelection.isEmpty { state.selectingNotes = false }
        pendingDeletion = []
    }

    /// The nearest note that isn't being deleted: the first one after the last
    /// casualty, else the last one before it, else nothing left to show.
    ///
    /// Static and pure so the choice can be checked without a window.
    static func survivor(after ids: Set<UUID>, in visible: [Note], current: UUID?) -> UUID? {
        guard let last = visible.lastIndex(where: { ids.contains($0.id) }) else { return current }
        if let next = visible[visible.index(after: last)...].first(where: { !ids.contains($0.id) }) {
            return next.id
        }
        return visible[..<last].last { !ids.contains($0.id) }?.id
    }

    // MARK: - Header

    private var chosen: [Note] { visibleNotes.filter { state.noteSelection.contains($0.id) } }

    private var subtitle: String {
        let count = visibleNotes.count
        if state.selectingNotes { return "\(chosen.count) of \(count) selected" }
        if !query.isEmpty { return count == 1 ? "1 match" : "\(count) matches" }
        return count == 1 ? "1 note" : "\(count) notes"
    }

    private var header: some View {
        PageHeader(state.folderFilter?.label ?? "All notes", subtitle: subtitle) {
            if state.selectingNotes { selectionActions } else {
                PageFilterField(state: state, placeholder: "Filter notes")
                newNoteButton
                ThemedDropdown(title: "Notes options", theme: theme, symbol: .ellipsis, options: [
                    DropdownOption("Select notes…", .circleCheck, enabled: !visibleNotes.isEmpty) { state.selectingNotes = true },
                    DropdownOption(showFolders ? "Hide folders" : "Show folders", .folder) { showFolders.toggle() },
                    .divider,
                    DropdownOption("Recently deleted (\(store.activeTrash().count))", .trash) { state.showingDeletedNotes = true }
                ])
            }
        }
        .overlay(alignment: .bottom) { PageLine() }
        .motion(Motion.fade, value: state.selectingNotes)
    }

    /// Takes the place of the page's actions while notes are being ticked.
    @ViewBuilder private var selectionActions: some View {
        let all = !visibleNotes.isEmpty && chosen.count == visibleNotes.count
        Button(all ? "Select none" : "Select all") { state.noteSelection = all ? [] : Set(visibleNotes.map(\.id)) }
            .buttonStyle(.secondaryAction).disabled(visibleNotes.isEmpty)
        ThemedDropdown(title: "Move to a folder", theme: theme, value: "Move to", symbol: .folder, outlined: true,
                       options: store.folders.map { folder in
            DropdownOption(folder.label) { store.move(noteIds: chosen.map(\.id), to: folder) }
        }).disabled(chosen.isEmpty).opacity(chosen.isEmpty ? 0.45 : 1)
        Button { pendingDeletion = chosen } label: { Label("Delete…", icon: .trash) }
            .buttonStyle(.secondaryAction).disabled(chosen.isEmpty)
        Button("Done") { state.endNoteSelection() }.buttonStyle(.primaryAction).help("Stop selecting (Esc)")
    }

    private var newNoteButton: some View {
        Button {
            state.search = ""
            let note = store.newNote(in: state.folderFilter ?? .scratch)
            state.activeNoteId = note.id
            state.activeBlock = 0
            state.endNoteSelection()
        } label: { Label("New note", icon: .plus) }
            .buttonStyle(.primaryAction)
            .help("New note in \(state.folderFilter?.label ?? Folder.scratch.label) (⌘N)")
    }

    // MARK: - Folders

    /// The inline folder text field — one piece of state, because it is one
    /// control: `folder == nil` is naming a new folder, otherwise it is
    /// renaming that one.
    private struct FolderEdit: Equatable {
        var folder: Folder?
        var text: String
    }

    private var folderPane: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text("Folders")
                    .font(Theme.font(.label, .medium))
                    .foregroundStyle(theme.muted)
                Spacer(minLength: 4)
                Button {
                    folderEdit = FolderEdit(folder: nil, text: "")
                    folderFieldFocused = true
                } label: {
                    GlyphIcon(.plus, .small)
                        .foregroundStyle(theme.muted)
                        .padding(3)
                        .hoverHighlight(theme, cornerRadius: Theme.Radius.small)
                }
                .buttonStyle(.flat)
                .help("New folder")
            }
            .padding(.horizontal, 10).padding(.top, 4).padding(.bottom, 6)

            // Scrolls because the list is no longer three fixed rows: enough
            // folders would otherwise push the pane past the bottom of the
            // window with no way to reach them.
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    folderList
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 16)
        .frame(width: Theme.scaled(168))
        .frame(maxHeight: .infinity)
        .background(theme.surface)
    }

    @ViewBuilder
    private var folderList: some View {
        folderRow(nil, label: "All notes", icon: .files, count: store.notes.count)

        ForEach(store.folders) { folder in
            if folderEdit?.folder == folder {
                folderField(placeholder: folder.label)
            } else {
                folderRow(
                    folder,
                    label: folder.label,
                    icon: .folder,
                    count: store.notes.filter { $0.folder == folder }.count
                )
                .contextMenu {
                    Button("Rename…") {
                        folderEdit = FolderEdit(folder: folder, text: folder.rawValue)
                        folderFieldFocused = true
                    }
                    // Scratch is where the notes of a deleted folder land,
                    // so it is the one folder that has to stay.
                    if folder != .scratch {
                        Button("Delete Folder", role: .destructive) { deleteFolder(folder) }
                    }
                }
            }
        }

        // Naming a new folder: the field sits at the end of the list,
        // where the folder itself is about to appear.
        if let edit = folderEdit, edit.folder == nil {
            folderField(placeholder: "Folder name")
        }
    }

    private func folderField(placeholder: String) -> some View {
        TextField(placeholder, text: Binding(
            get: { folderEdit?.text ?? "" },
            set: { folderEdit?.text = $0 }
        ))
        .textFieldStyle(.plain)
        .font(Theme.font(.body))
        .foregroundStyle(theme.text)
        .focused($folderFieldFocused)
        // Focus is taken here rather than where the edit starts: the field
        // doesn't exist yet at that point, so a `@FocusState` set from the
        // button would land on nothing.
        .onAppear { folderFieldFocused = true }
        .onSubmit { commitFolderEdit() }
        // Escape abandons the name. Without this it would fall through to the
        // window, which reads Escape as "close" — a heavy answer to a typo.
        .onExitCommand { cancelFolderEdit() }
        // Clicking away is a cancel, not a commit: a half-typed name shouldn't
        // become a folder because focus moved.
        .onChange(of: folderFieldFocused) { _, focused in
            if !focused { folderEdit = nil }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(theme.field)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                .strokeBorder(theme.line, lineWidth: 1)
        )
    }

    private func cancelFolderEdit() {
        folderEdit = nil
        folderFieldFocused = false
    }

    private func commitFolderEdit() {
        guard let edit = folderEdit,
              !edit.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if let existing = edit.folder {
            store.renameFolder(existing, to: edit.text)
            // Follow the rename, so the pane doesn't jump back to All notes.
            if state.folderFilter == existing { state.folderFilter = Folder(edit.text) }
        } else if let created = store.addFolder(named: edit.text) {
            state.folderFilter = created
        }
        folderEdit = nil
        folderFieldFocused = false
    }

    private func deleteFolder(_ folder: Folder) {
        if state.folderFilter == folder { state.folderFilter = nil }
        store.deleteFolder(folder)
    }

    private func folderRow(_ folder: Folder?, label: String, icon: Glyph, count: Int) -> some View {
        let selected = state.folderFilter == folder
        return Button {
            state.folderFilter = folder
            // A selection made under one filter would act on notes you can no
            // longer see, so changing filter ends it.
            state.endNoteSelection()
        } label: {
            HStack(spacing: 9) {
                GlyphIcon(icon)
                Text(label).font(Theme.font(.body)).lineLimit(1)
                Spacer(minLength: 4)
                Text("\(count)").font(Theme.code(.caption)).foregroundStyle(theme.muted)
            }
            .foregroundStyle(selected ? theme.text : theme.muted)
            .padding(.horizontal, 10).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? theme.accentSoft : .clear)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
        }
        .buttonStyle(.flat)
        .modifier(FolderDrop(folder: folder, theme: theme) { ids in
            guard let folder else { return }
            store.move(noteIds: ids, to: folder)
        })
    }

    /// Notes dropped on a folder row are filed there. "All notes" isn't a
    /// folder, so it takes no drops.
    private struct FolderDrop: ViewModifier {
        let folder: Folder?
        let theme: Theme
        let onDrop: ([UUID]) -> Void

        @State private var targeted = false

        func body(content: Content) -> some View {
            guard folder != nil else { return AnyView(content) }
            return AnyView(
                content
                    .background(
                        RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                            .fill(targeted ? theme.accentSoft : .clear)
                    )
                    .dropDestination(for: String.self) { payload, _ in
                        let ids = payload.flatMap(NoteDrag.ids(from:))
                        guard !ids.isEmpty else { return false }
                        onDrop(ids)
                        return true
                    } isTargeted: { targeted = $0 }
            )
        }
    }

    // MARK: - Editor

    @ViewBuilder private var editorPane: some View {
        if let note = activeNote {
            NoteEditor(state: state, store: store, note: note, onDelete: { pendingDeletion = [note] })
                .id(note.id)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var emptyPage: some View {
        EmptyMessage(query.isEmpty ? "No notes here yet" : "No matching notes",
                     query.isEmpty ? "Create a note and start writing." : "Change or clear the filter to see more.") {
            if query.isEmpty { newNoteButton } else {
                Button("Clear filter") { state.search = "" }.buttonStyle(.secondaryAction)
            }
        }
        .padding(.top, 120).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}
