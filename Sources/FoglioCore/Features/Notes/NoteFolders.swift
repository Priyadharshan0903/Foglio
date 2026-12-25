import SwiftUI

/// The folders beside the note list. Notes can be dropped on them.
struct NoteFolders: View {
    @Bindable var state: AppState
    let store: Store
    @State private var edit: FolderEdit?
    @State private var deleting: Folder?
    @FocusState private var naming: Bool
    @Environment(\.theme) private var theme

    /// Without a folder, the name is for a new one.
    private struct FolderEdit: Equatable {
        var folder: Folder?
        var text: String
    }

    var body: some View {
        let counts = Dictionary(grouping: store.notes, by: \.folder).mapValues(\.count)
        VStack(alignment: .leading, spacing: 2) {
            FolderRow(label: "All notes", icon: .files, count: store.notes.count, active: state.folderFilter == nil && !state.showingDeletedNotes) { state.showFolder(nil) }
            HStack {
                Text("Folders").font(Theme.font(.label, .medium)).foregroundStyle(theme.muted).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                Button { edit = FolderEdit(text: "") } label: {
                    GlyphIcon(.plus, .small).foregroundStyle(theme.muted)
                        .frame(width: Theme.scaled(24), height: Theme.scaled(24)).hoverHighlight(theme, cornerRadius: Theme.Radius.small)
                }.buttonStyle(.flat).help("New folder").accessibilityLabel("New folder")
            }.padding(.leading, 9).padding(.trailing, 5).padding(.top, 12).padding(.bottom, 2)
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(store.folders) { folder in
                        if edit?.folder == folder { nameField } else { row(folder, count: counts[folder] ?? 0) }
                    }
                    if let edit, edit.folder == nil { nameField }
                }
            }.scrollIndicators(.never)
            FolderRow(label: "Recently deleted", icon: .trash, count: store.activeTrash().count, active: state.showingDeletedNotes) {
                if !state.showingDeletedNotes { state.showingDeletedNotes = true }
            }.help("Notes deleted in the last \(Store.trashRetentionDays) days")
        }
        .padding(8).frame(maxHeight: .infinity, alignment: .top)
        .motion(value: store.folders)
        .confirmationDialog("Delete the folder “\(deleting?.label ?? "")”?",
                            isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } }, titleVisibility: .visible) {
            Button("Delete folder", role: .destructive) { if let deleting { delete(deleting) } }
        } message: {
            Text("Its notes are kept and move to \(Folder.scratch.label).")
        }
    }

    /// Notes of a deleted folder move to Scratch, so that one has to stay.
    private func row(_ folder: Folder, count: Int) -> some View {
        FolderRow(label: folder.label, icon: .folder, count: count, active: state.folderFilter == folder && !state.showingDeletedNotes,
                  options: [DropdownOption("Rename…", .pencil) { rename(folder) }]
                    + (folder == .scratch ? [] : [DropdownOption("Delete folder…", .trash) { requestDelete(folder) }])) { state.showFolder(folder) }
            .contextMenu {
                Button("Rename…") { rename(folder) }
                if folder != .scratch { Button("Delete folder…", role: .destructive) { requestDelete(folder) } }
            }
            .modifier(FolderDrop(theme: theme) { store.move(noteIds: $0, to: folder) })
    }

    /// Takes the caret as it appears, because it does not exist yet when naming
    /// starts. Clicking elsewhere cancels, so half a name is never saved.
    private var nameField: some View {
        TextField("Folder name", text: Binding { edit?.text ?? "" } set: { edit?.text = $0 })
            .textFieldStyle(.plain).font(Theme.font(.body)).foregroundStyle(theme.text)
            .focused($naming)
            .onAppear { naming = true }
            .onSubmit(save)
            .onExitCommand { edit = nil }
            .onChange(of: naming) { _, focused in if !focused { edit = nil } }
            .padding(.horizontal, 9).frame(height: Theme.Size.row)
            .background(theme.field, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
            .overlay { RoundedRectangle(cornerRadius: Theme.Radius.control).strokeBorder(theme.accentDeep) }
    }

    private func rename(_ folder: Folder) { edit = FolderEdit(folder: folder, text: folder.rawValue) }

    private func save() {
        guard let edit, !edit.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if let folder = edit.folder {
            store.renameFolder(folder, to: edit.text)
            if state.folderFilter == folder { state.folderFilter = Folder(edit.text) }
        } else if let folder = store.addFolder(named: edit.text) { state.showFolder(folder) }
        self.edit = nil
    }

    /// An empty folder loses nothing, so it goes without asking.
    private func requestDelete(_ folder: Folder) {
        if store.notes.contains(where: { $0.folder == folder }) { deleting = folder } else { delete(folder) }
    }

    /// Clears the filter in place, so tidying folders never leaves Recently deleted.
    private func delete(_ folder: Folder) {
        if state.folderFilter == folder {
            if state.showingDeletedNotes { state.folderFilter = nil } else { state.showFolder(nil) }
        }
        store.deleteFolder(folder)
    }
}

/// The options take the place of the count while the row is hovered or the
/// button has focus. They stay mounted so keyboard and VoiceOver can reach them.
private struct FolderRow: View {
    let label: String
    let icon: Glyph
    let count: Int
    let active: Bool
    var options: [DropdownOption] = []
    let action: () -> Void
    @State private var hovering = false
    @FocusState private var optionsFocused: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        let showsOptions = (hovering || optionsFocused) && !options.isEmpty
        Button(action: action) {
            HStack(spacing: 9) {
                GlyphIcon(icon).foregroundStyle(active ? theme.text : theme.muted)
                Text(label).font(Theme.font(.body, active ? .medium : .regular)).lineLimit(1)
                Spacer(minLength: 4)
                Text("\(count)").font(Theme.font(.caption)).monospacedDigit().foregroundStyle(theme.muted)
                    .contentTransition(.numericText()).motion(value: count).opacity(showsOptions || count == 0 ? 0 : 1)
            }
            .foregroundStyle(active ? theme.text : theme.muted)
            .padding(.horizontal, 9).frame(height: Theme.Size.row)
            .background(active ? theme.selected : .clear, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
            .hoverHighlight(theme, cornerRadius: Theme.Radius.control, active: !active)
        }
        .buttonStyle(.flat)
        .accessibilityLabel("\(label), \(count)").accessibilityAddTraits(active ? .isSelected : [])
        .overlay(alignment: .trailing) {
            if !options.isEmpty {
                ThemedDropdown(title: "\(label) options", theme: theme, symbol: .ellipsis, options: options)
                    .focused($optionsFocused).opacity(showsOptions ? 1 : 0).allowsHitTesting(showsOptions).padding(.trailing, 1)
            }
        }
        .onHover { hovering = $0 }
    }
}

private struct FolderDrop: ViewModifier {
    let theme: Theme
    let onDrop: ([UUID]) -> Void
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if targeted { RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous).strokeBorder(theme.accentDeep, lineWidth: 1.5) }
            }
            .dropDestination(for: String.self) { payload, _ in
                let ids = payload.flatMap(NoteDrag.ids(from:))
                if !ids.isEmpty { onDrop(ids) }
                return !ids.isEmpty
            } isTargeted: { targeted = $0 }
    }
}
