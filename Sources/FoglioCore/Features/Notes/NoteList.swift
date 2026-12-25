import SwiftUI

/// The notes to choose from, by when they were last edited.
struct NoteList: View {
    @Bindable var state: AppState
    /// Newest first.
    let notes: [Note]
    let activeID: UUID?
    let folders: [Folder]
    let onMove: ([UUID], Folder) -> Void
    let onDelete: ([Note]) -> Void
    @FocusState private var focused: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    let groups = NotePeriod.groups(notes)
                    ForEach(groups, id: \.period) { group in
                        Text(group.period.label).font(Theme.font(.caption, .medium)).foregroundStyle(theme.muted)
                            .padding(.horizontal, 10).padding(.top, group.period == groups.first?.period ? 10 : 18).padding(.bottom, 4)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(group.notes) { row($0, in: group.period) }
                    }
                }
                .padding(.horizontal, 8).padding(.bottom, 12)
                .motion(value: state.selectingNotes)
            }
            .focusable(interactions: .edit).focused($focused).focusEffectDisabled()
            .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                guard !state.selectingNotes else { return .ignored }
                if let next = step(press.key == .upArrow ? -1 : 1) {
                    state.activeNoteId = next; state.activeBlock = nil
                    scroll.scrollTo(next)
                }
                return .handled
            }
            .onDeleteCommand {
                if state.selectingNotes {
                    let chosen = notes.filter { state.noteSelection.contains($0.id) }
                    if !chosen.isEmpty { onDelete(chosen) }
                } else if let note = notes.first(where: { $0.id == activeID }) {
                    onDelete([note])
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func step(_ steps: Int) -> UUID? {
        guard let index = notes.firstIndex(where: { $0.id == activeID }), notes.indices.contains(index + steps) else { return nil }
        return notes[index + steps].id
    }

    private func row(_ note: Note, in period: NotePeriod) -> some View {
        let ticked = state.noteSelection.contains(note.id)
        let highlighted = state.selectingNotes ? ticked : note.id == activeID
        let open = highlighted && !state.selectingNotes
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
        return Button { choose(note) } label: {
            HStack(alignment: .top, spacing: 9) {
                if state.selectingNotes { TickMark(on: ticked).transition(.opacity) }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(note.displayTitle).font(Theme.font(.body, .medium)).foregroundStyle(theme.text)
                        Spacer(minLength: 0)
                        Text(period == .yesterday ? Clock.hhmm(note.updatedAt) : Relative.label(for: note.updatedAt)).font(Theme.font(.caption)).monospacedDigit()
                            .foregroundStyle(theme.muted).fixedSize()
                    }.lineLimit(1)
                    if !note.snippet.isEmpty {
                        Text(note.snippet).font(Theme.font(.label)).foregroundStyle(theme.muted).lineLimit(2).lineSpacing(2)
                    }
                    if state.folderFilter == nil || note.pin != nil { context(note).padding(.top, 3) }
                }
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 10).padding(.vertical, Theme.spaced(9)).frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if open {
                    shape.fill(theme.raised).overlay { shape.strokeBorder(theme.line) }
                        .shadow(color: .black.opacity(Appearance.current.shadows ? 0.07 : 0), radius: 1, y: 1)
                } else if highlighted { shape.fill(theme.selected) }
            }
            .hoverHighlight(theme, cornerRadius: Theme.Radius.control, active: !highlighted)
            .contentShape(shape)
        }
        .buttonStyle(.flat).id(note.id)
        .draggable(NoteDrag.payload(for: note, selection: state.noteSelection))
        .contextMenu { menu(note) }
        .accessibilityAddTraits(highlighted ? .isSelected : [])
    }

    /// Where the note is filed, and the task it is linked to.
    private func context(_ note: Note) -> some View {
        HStack(spacing: 5) {
            if state.folderFilter == nil {
                Text(note.folder.label).layoutPriority(1).accessibilityLabel("In \(note.folder.label)")
                if note.pin != nil { Text("·").accessibilityHidden(true) }
            }
            if let pin = note.pin {
                GlyphIcon(.link, .small)
                Text(pin).accessibilityLabel("Linked to \(pin)")
            }
        }.font(Theme.font(.caption)).foregroundStyle(theme.muted).lineLimit(1)
    }

    private func choose(_ note: Note) {
        focused = true
        guard !state.selectingNotes else { state.noteSelection.formSymmetricDifference([note.id]); return }
        state.activeNoteId = note.id
        // An empty note opens ready for its title.
        state.activeBlock = note.title.isEmpty && note.body.isEmpty ? 0 : nil
    }

    /// The whole selection when the note is part of it, otherwise only the note.
    private func targets(of note: Note) -> [Note] {
        state.noteSelection.contains(note.id) ? notes.filter { state.noteSelection.contains($0.id) } : [note]
    }

    @ViewBuilder private func menu(_ note: Note) -> some View {
        let targets = targets(of: note)
        Menu("Move to") {
            ForEach(folders) { folder in
                Button(folder.label) { onMove(targets.map(\.id), folder) }.disabled(targets.allSatisfy { $0.folder == folder })
            }
        }
        Button(state.selectingNotes ? "Stop selecting" : "Select…") {
            if state.selectingNotes { state.endNoteSelection() } else {
                state.selectingNotes = true; state.noteSelection = [note.id]
            }
        }
        Divider()
        Button(targets.count == 1 ? "Delete note…" : "Delete \(targets.count) notes…", role: .destructive) { onDelete(targets) }
    }
}

/// The folders above the note list, for when they have no column of their own.
/// Notes can be dropped on them.
struct NoteFolderBar: View {
    @Bindable var state: AppState
    let store: Store
    @State private var naming = false
    @State private var renaming: Folder?
    @State private var name = ""
    @State private var deleting: Folder?
    @Environment(\.theme) private var theme

    private static let all = "all notes"

    var body: some View {
        let counts = Dictionary(grouping: store.notes, by: \.folder).mapValues(\.count)
        HStack(spacing: 0) {
            ScrollViewReader { scroll in
                ScrollView(.horizontal) {
                    HStack(spacing: 2) {
                        FolderPill(label: "All", count: store.notes.count, active: state.folderFilter == nil) { state.showFolder(nil) }
                            .accessibilityLabel("All notes, \(store.notes.count)").id(Self.all)
                        ForEach(store.folders) { folder in pill(folder, count: counts[folder] ?? 0) }
                    }.padding(.leading, Self.margin).padding(.trailing, Self.fade)
                }
                .scrollIndicators(.never)
                .mask {
                    HStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: Self.margin)
                        Rectangle()
                        LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: Self.fade)
                    }
                }
                .onChange(of: state.folderFilter, initial: true) { _, folder in Motion.perform { scroll.scrollTo(folder?.id ?? Self.all, anchor: .center) } }
            }
            menu.padding(.trailing, Self.margin)
        }
        .frame(height: Theme.Size.listRow)
        .motion(value: store.folders)
        .alert(renaming == nil ? "New folder" : "Rename folder", isPresented: $naming) {
            TextField("Folder name", text: $name)
            Button(renaming == nil ? "Create" : "Rename", action: save)
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete the folder “\(deleting?.label ?? "")”?",
                            isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } }, titleVisibility: .visible) {
            Button("Delete folder", role: .destructive) { if let deleting { delete(deleting) } }
        } message: {
            Text("Its notes are kept and move to \(Folder.scratch.label).")
        }
    }

    private static let margin: CGFloat = 8
    /// The pills fade out over this distance where more of them follow.
    private static let fade: CGFloat = 16

    /// Notes of a deleted folder move to Scratch, so that one has to stay.
    private func pill(_ folder: Folder, count: Int) -> some View {
        FolderPill(label: folder.label, count: count, active: state.folderFilter == folder,
                   onDrop: { store.move(noteIds: $0, to: folder) }) { state.showFolder(folder) }
            .accessibilityLabel("\(folder.label), \(count)")
            .contextMenu {
                Button("Rename…") { edit(folder) }
                if folder != .scratch { Button("Delete folder…", role: .destructive) { requestDelete(folder) } }
            }
            .id(folder.id)
    }

    /// Reaches the folders that are scrolled out of view.
    private var menu: some View {
        ThemedDropdown(title: "Folders", theme: theme, symbol: .chevronDown, options: [
            DropdownOption("All notes", .files, selected: state.folderFilter == nil) { state.showFolder(nil) }, .divider
        ] + store.folders.map { folder in
            DropdownOption(folder.label, .folder, selected: state.folderFilter == folder) { state.showFolder(folder) }
        } + [.divider, DropdownOption("New folder…", .plus) { edit(nil) }])
    }

    private func edit(_ folder: Folder?) {
        renaming = folder; name = folder?.rawValue ?? ""; naming = true
    }

    private func save() {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if let folder = renaming {
            store.renameFolder(folder, to: name)
            if state.folderFilter == folder { state.folderFilter = Folder(name) }
        } else if let folder = store.addFolder(named: name) { state.showFolder(folder) }
    }

    /// An empty folder loses nothing, so it goes without asking.
    private func requestDelete(_ folder: Folder) {
        if store.notes.contains(where: { $0.folder == folder }) { deleting = folder } else { delete(folder) }
    }

    private func delete(_ folder: Folder) {
        if state.folderFilter == folder { state.showFolder(nil) }
        store.deleteFolder(folder)
    }
}

private struct FolderPill: View {
    let label: String
    let count: Int
    let active: Bool
    /// Without this, notes cannot be dropped here.
    var onDrop: (([UUID]) -> Void)?
    let action: () -> Void
    @State private var targeted = false
    @Environment(\.theme) private var theme

    var body: some View {
        let corner = Theme.Radius.small
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        Button(action: action) {
            HStack(spacing: 5) {
                Text(label).font(Theme.font(.label, .medium)).foregroundStyle(active ? theme.text : theme.muted)
                if count > 0 { Text("\(count)").font(Theme.font(.caption)).monospacedDigit().foregroundStyle(theme.muted) }
            }
            .fixedSize().padding(.horizontal, 8).frame(height: Theme.scaled(26))
            .background(active ? theme.selected : .clear, in: shape)
            .hoverHighlight(theme, cornerRadius: corner, active: !active)
            .overlay { shape.strokeBorder(targeted ? theme.accentDeep : .clear, lineWidth: 1.5) }
        }
        .buttonStyle(.flat).accessibilityAddTraits(active ? .isSelected : [])
        .dropDestination(for: String.self) { payload, _ in
            let ids = payload.flatMap(NoteDrag.ids(from:))
            guard let onDrop, !ids.isEmpty else { return false }
            onDrop(ids)
            return true
        } isTargeted: { targeted = $0 && onDrop != nil }
    }
}

/// The box beside something that can be chosen along with others.
struct TickMark: View {
    let on: Bool
    @Environment(\.theme) private var theme
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.small * 0.75, style: .continuous)
        ZStack {
            shape.fill(on ? theme.accent : .clear)
            shape.strokeBorder(on ? .clear : theme.muted, lineWidth: 1.5)
            if on { GlyphIcon(.check, .small).foregroundStyle(theme.onAccent) }
        }.frame(width: Theme.scaled(16), height: Theme.scaled(16))
    }
}

/// What a dragged note row carries.
///
/// A plain string rather than a custom `Transferable`: both ends are this app,
/// and a string drops harmlessly into anything else. Dragging a note that is
/// part of a selection brings the whole selection, which is what dragging one
/// of several highlighted things means everywhere else.
enum NoteDrag {
    static func payload(for note: Note, selection: Set<UUID>) -> String {
        let ids = selection.contains(note.id) ? Array(selection) : [note.id]
        return ids.map(\.uuidString).joined(separator: " ")
    }

    static func ids(from payload: String) -> [UUID] {
        payload.split(separator: " ").compactMap { UUID(uuidString: String($0)) }
    }
}

/// "14:20" today, "Yesterday", a weekday inside the last week, else "3 Aug".
enum Relative {
    static func label(for date: Date) -> String {
        let cal = Calendar.current
        let f = DateFormatter()
        if cal.isDateInToday(date) {
            f.dateFormat = "HH:mm"
        } else if cal.isDateInYesterday(date) {
            return "Yesterday"
        } else if let days = cal.dateComponents([.day], from: date, to: Date()).day, days < 7 {
            f.dateFormat = "EEE"
        } else {
            f.dateFormat = "d MMM"
        }
        return f.string(from: date)
    }
}
