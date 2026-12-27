import SwiftUI

/// The notes in the selected folder and the open one, with the folders above
/// the list or, when chosen, in a column of their own.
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
    @State private var width: CGFloat = 1000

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
        HStack(spacing: 0) {
            if showsFolders {
                NoteFolders(state: state, store: store).frame(width: Theme.scaled(190))
                    .transition(.move(edge: .leading).combined(with: .opacity))
                ColumnLine()
            }
            if state.showingDeletedNotes { DeletedNotes(state: state, store: store) }
            else if showsFolders && visibleNotes.isEmpty { emptyPage } else {
                listPane
                ColumnLine()
                if visibleNotes.isEmpty { emptyPage } else { editorPane }
            }
        }
        .pageBar(theme) {
            if state.showingDeletedNotes { DeletedNotesHeader(state: state, store: store) } else { header }
        }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width = $0 }
        .background(theme.page).environment(\.theme, theme)
        // A teammate can rename the folder that is shown.
        .onChange(of: store.folders) { _, folders in
            if let folder = state.folderFilter, !folders.contains(folder) { state.folderFilter = nil }
        }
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
            Text((store.isTeam ? "Shared notes are deleted for everyone in the team. " : "")
                + "You can restore deleted notes from Recently deleted for \(Store.trashRetentionDays) days.")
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

    /// A narrow window keeps its space for the note, with the folders above the
    /// list instead.
    private var fitsFolders: Bool { width >= Theme.scaled(900) }
    private var showsFolders: Bool { state.noteFoldersVisible && fitsFolders }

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
                PageFilterField(state: state, placeholder: "Filter notes", width: fitsFolders ? 220 : 150)
                newNoteButton
                ThemedDropdown(title: "Notes options", theme: theme, symbol: .ellipsis, options: [
                    DropdownOption("Select notes…", .circleCheck, enabled: !visibleNotes.isEmpty) { state.selectingNotes = true },
                    DropdownOption(state.noteFoldersVisible ? "Hide folders" : "Show folders", .folder, enabled: fitsFolders) {
                        Motion.perform { state.noteFoldersVisible.toggle() }
                    },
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

    // MARK: - List and editor

    /// The folders stay when the chosen one is empty, to get back out of it.
    private var listPane: some View {
        VStack(spacing: 0) {
            if !showsFolders { NoteFolderBar(state: state, store: store) }
            if visibleNotes.isEmpty { Spacer(minLength: 0) } else {
                NoteList(state: state, notes: visibleNotes, activeID: activeNote?.id, folders: store.folders,
                         onMove: { store.move(noteIds: $0, to: $1) }, onDelete: { pendingDeletion = $0 })
            }
        }
        .frame(width: Theme.scaled(fitsFolders && !showsFolders ? 284 : 264))
        // The page header is glass, and a tint must not run up behind it.
        .background(theme.track, ignoresSafeAreaEdges: [])
    }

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
